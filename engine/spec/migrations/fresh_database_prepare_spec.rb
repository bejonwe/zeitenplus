# frozen_string_literal: true

require_relative '../engine_helper'
require 'json'
require 'open3'
require 'tmpdir'
require 'uri'

# Proves and guards against the fresh-database `db:prepare` trap:
#
# Upstream's `db/schema.rb` calls `assume_migrated_upto_version(schema_version)`
# across every path in `config.paths['db/migrate']`. If the engine's
# `db/migrate` directory is in that array and an upstream release has a schema
# version newer than the plus migrations (`20261203…`), `db:prepare` marks all
# plus migrations as run without creating the `plus_*` tables.
#
# Keeping the engine's migrations in their own MigrationContext and running them
# via `zeitenplus:db:migrate` (and enhancing `db:prepare`) keeps both fresh
# installs and existing production databases working.
RSpec.describe 'fresh database migration isolation' do
  def plus_tables
    %w[
      plus_token_permissions
      plus_external_refs
      plus_email_routing_rules
      plus_time_session_spans
      plus_active_time_sessions
    ]
  end

  def plus_versions
    %w[
      20261203120000
      20261203120100
      20261203120200
      20261203130000
      20261208120000
    ]
  end

  def database_url_for(db_name)
    base = ENV.fetch('DATABASE_URL', nil)
    if base.present?
      uri = URI.parse(base)
      uri.path = "/#{db_name}"
      return uri.to_s
    end

    cfg = ActiveRecord::Base.connection_db_config.configuration_hash
    host = cfg[:host] || 'localhost'
    port = cfg[:port] || 5432
    user = cfg[:username] || 'postgres'
    pass = cfg[:password]
    auth = pass ? "#{user}:#{pass}" : user
    "postgresql://#{auth}@#{host}:#{port}/#{db_name}"
  end

  def with_admin_connection
    conn = begin
      PG.connect(database_url_for('postgres'))
    rescue PG::Error
      PG.connect(ENV['DATABASE_URL'].presence || database_url_for('zeitenplus_test'))
    end
    yield conn
  ensure
    conn&.close
  end

  def recreate_temp_database!(db_name)
    drop_temp_database!(db_name)
    with_admin_connection do |conn|
      conn.exec("CREATE DATABASE #{PG::Connection.quote_ident(db_name)}")
    end
  end

  def drop_temp_database!(db_name)
    with_admin_connection do |conn|
      conn.exec('SET client_min_messages TO warning')
      conn.exec("DROP DATABASE IF EXISTS #{PG::Connection.quote_ident(db_name)} WITH (FORCE)")
    end
  end

  def write_future_schema!(dir)
    schema_path = File.join(dir, 'schema.rb')
    content = File.read(Rails.root.join('db/schema.rb'))
    rewritten = content.sub(/define\(version:\s*[\d_]+\)/, 'define(version: 2099_01_01_000000)')
    raise 'Could not rewrite schema version' unless rewritten.include?('2099_01_01_000000')

    File.write(schema_path, rewritten)
    schema_path
  end

  def inspect_db(db_url)
    conn = PG.connect(db_url)
    tables = conn.exec_params(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
      ['public']
    ).column_values(0)
    versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
    { tables: plus_tables & tables, versions: versions }
  ensure
    conn&.close
  end

  def run_manual_migration_sequence!(db_url, schema_path)
    script = <<~'RUBY'
      require 'json'
      require 'pg'

      original_stdout = $stdout
      $stdout = $stderr

      require './config/environment'
      Rails.application.load_tasks
      ActiveRecord::Migration.verbose = false

      plus_tables = ENV.fetch('PLUS_TABLES').split(',')

      snapshot = lambda do
        conn = PG.connect(ENV.fetch('DATABASE_URL'))
        begin
          tables = conn.exec_params(
            'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
            ['public']
          ).column_values(0)
          versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
          { tables: plus_tables & tables, versions: versions }
        ensure
          conn.close
        end
      end

      Rake::Task['db:schema:load'].invoke
      after_load = snapshot.call

      Rake::Task['zeitenplus:db:migrate'].invoke
      after_migrate = snapshot.call

      Rake::Task['zeitenplus:db:migrate'].reenable
      Rake::Task['zeitenplus:db:migrate'].invoke
      after_second = snapshot.call

      $stdout = original_stdout
      puts JSON.generate(
        after_load: after_load,
        after_migrate: after_migrate,
        after_second: after_second
      )
    RUBY

    env = {
      'DATABASE_URL' => db_url,
      'RAILS_ENV' => 'test',
      'SCHEMA' => schema_path,
      'PLUS_TABLES' => plus_tables.join(','),
      # Upstream eager-loads in test when CI is set; eager loading queries
      # tables (e.g. Sortable#column_names) that an empty database lacks.
      'CI' => nil
    }
    stdout, stderr, status = Open3.capture3(env, 'bundle', 'exec', 'ruby', '-e', script, chdir: Rails.root.to_s)
    raise "manual migration sequence failed (exit #{status.exitstatus}):\n#{stderr}\n#{stdout}" unless status.success?

    JSON.parse(stdout, symbolize_names: true)
  end

  def run_db_prepare!(db_url, schema_path)
    env = {
      'DATABASE_URL' => db_url,
      'RAILS_ENV' => 'test',
      'SCHEMA' => schema_path,
      'CI' => nil
    }
    output, status = Open3.capture2e(env, 'bundle', 'exec', 'rails', 'db:prepare', chdir: Rails.root.to_s)
    raise "rails db:prepare failed (exit #{status.exitstatus}):\n#{output}" unless status.success?

    output
  end

  before(:context) do
    @temp_dir = Dir.mktmpdir('zeitenplus_schema')
    @manual_db_name = "zeitenplus_prepare_manual_#{Process.pid}"
    @auto_db_name = "zeitenplus_prepare_auto_#{Process.pid}"
    @manual_db_url = database_url_for(@manual_db_name)
    @auto_db_url = database_url_for(@auto_db_name)

    schema_path = write_future_schema!(@temp_dir)
    recreate_temp_database!(@manual_db_name)
    recreate_temp_database!(@auto_db_name)

    # Wait for both subprocesses before raising so after(:context) never drops
    # a database one of them is still using.
    threads = [
      Thread.new { run_manual_migration_sequence!(@manual_db_url, schema_path) },
      Thread.new { run_db_prepare!(@auto_db_url, schema_path) }
    ]
    threads.each do |t|
      t.report_on_exception = false
      t.join
    rescue StandardError
      nil
    end
    @manual_results = threads.first.value
    threads.last.value
    @after_prepare = inspect_db(@auto_db_url)
  end

  after(:context) do
    drop_temp_database!(@manual_db_name) if @manual_db_name
    drop_temp_database!(@auto_db_name) if @auto_db_name
    FileUtils.rm_rf(@temp_dir) if @temp_dir
  end

  it 'does not let a newer upstream schema skip plus migrations, and creates plus tables via zeitenplus:db:migrate' do
    expect(@manual_results.dig(:after_load, :tables)).to be_empty
    expect(@manual_results.dig(:after_load, :versions) & plus_versions).to be_empty

    expect(@manual_results.dig(:after_migrate, :tables)).to match_array(plus_tables)
    expect(@manual_results.dig(:after_migrate, :versions)).to include(*plus_versions)
  end

  it 'is idempotent when plus migrations are already recorded in schema_migrations (existing production DB)' do
    expect(@manual_results.dig(:after_second, :tables)).to match_array(plus_tables)
    expect(@manual_results.dig(:after_second, :versions)).to include(*plus_versions)
  end

  it 'runs plus migrations automatically during db:prepare on an empty database, even with a newer upstream schema' do
    expect(@after_prepare[:tables]).to match_array(plus_tables)
    expect(@after_prepare[:versions]).to include(*plus_versions)
  end
end
