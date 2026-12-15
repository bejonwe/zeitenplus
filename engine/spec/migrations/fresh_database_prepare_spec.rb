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
# Keeping the engine's migrations in their own MigrationContext backed by
# `plus_schema_migrations` and running them via `zeitenplus:db:migrate` (plus
# enhancing `db:prepare` and reconciling legacy `schema_migrations` entries
# before `db:migrate` / `db:prepare`) keeps both fresh installs and existing
# production databases working even when upstream uses a colliding timestamp.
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

  def plus_only_versions
    %w[
      20261203120000
      20261203120100
      20261203120200
      20261203130000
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
    core_versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
    plus_versions = if tables.include?('plus_schema_migrations')
                      conn.exec('SELECT version FROM plus_schema_migrations').column_values(0).map(&:to_s)
                    else
                      []
                    end
    { tables: plus_tables & tables, core_versions: core_versions, plus_versions: plus_versions }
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
          core_versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
          plus_versions = if tables.include?('plus_schema_migrations')
                            conn.exec('SELECT version FROM plus_schema_migrations').column_values(0).map(&:to_s)
                          else
                            []
                          end
          { tables: plus_tables & tables, core_versions: core_versions, plus_versions: plus_versions }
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

  def run_legacy_upgrade_sequence!(db_url, schema_path)
    script = <<~'RUBY'
      require 'json'
      require 'pg'

      original_stdout = $stdout
      $stdout = $stderr

      require './config/environment'
      Rails.application.load_tasks
      ActiveRecord::Migration.verbose = false

      plus_tables = ENV.fetch('PLUS_TABLES').split(',')
      plus_versions = ENV.fetch('PLUS_VERSIONS').split(',')

      snapshot = lambda do
        conn = PG.connect(ENV.fetch('DATABASE_URL'))
        begin
          tables = conn.exec_params(
            'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
            ['public']
          ).column_values(0)
          core_versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
          plus_versions_in_db = if tables.include?('plus_schema_migrations')
                                  conn.exec('SELECT version FROM plus_schema_migrations').column_values(0).map(&:to_s)
                                else
                                  []
                                end
          { tables: plus_tables & tables, core_versions: core_versions, plus_versions: plus_versions_in_db }
        ensure
          conn.close
        end
      end

      Rake::Task['db:schema:load'].invoke
      Rake::Task['zeitenplus:db:migrate'].invoke

      conn = PG.connect(ENV.fetch('DATABASE_URL'))
      begin
        conn.exec('DROP TABLE IF EXISTS plus_schema_migrations')
        conn.exec('ALTER TABLE conversation_invitations DROP COLUMN IF EXISTS sent_at')
        plus_versions.each do |version|
          conn.exec_params('INSERT INTO schema_migrations (version) VALUES ($1) ON CONFLICT DO NOTHING', [version])
        end
      ensure
        conn.close
      end

      Rake::Task['zeitenplus:db:reconcile_legacy_versions'].invoke
      after_reconcile = snapshot.call

      Rake::Task['zeitenplus:db:migrate'].reenable
      Rake::Task['zeitenplus:db:migrate'].invoke
      after_migrate = snapshot.call

      $stdout = original_stdout
      puts JSON.generate(
        after_reconcile: after_reconcile,
        after_migrate: after_migrate,
        migrate_prerequisites: Rake::Task['db:migrate'].prerequisites,
        prepare_prerequisites: Rake::Task['db:prepare'].prerequisites
      )
    RUBY

    env = {
      'DATABASE_URL' => db_url,
      'RAILS_ENV' => 'test',
      'SCHEMA' => schema_path,
      'PLUS_TABLES' => plus_tables.join(','),
      'PLUS_VERSIONS' => plus_versions.join(','),
      'CI' => nil
    }
    stdout, stderr, status = Open3.capture3(env, 'bundle', 'exec', 'ruby', '-e', script, chdir: Rails.root.to_s)
    raise "legacy upgrade sequence failed (exit #{status.exitstatus}):\n#{stderr}\n#{stdout}" unless status.success?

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
    @legacy_db_name = "zeitenplus_prepare_legacy_#{Process.pid}"
    @manual_db_url = database_url_for(@manual_db_name)
    @auto_db_url = database_url_for(@auto_db_name)
    @legacy_db_url = database_url_for(@legacy_db_name)

    schema_path = write_future_schema!(@temp_dir)
    recreate_temp_database!(@manual_db_name)
    recreate_temp_database!(@auto_db_name)
    recreate_temp_database!(@legacy_db_name)

    # Wait for all subprocesses before raising so after(:context) never drops
    # a database one of them is still using.
    threads = [
      Thread.new { run_manual_migration_sequence!(@manual_db_url, schema_path) },
      Thread.new { run_db_prepare!(@auto_db_url, schema_path) },
      Thread.new { run_legacy_upgrade_sequence!(@legacy_db_url, schema_path) }
    ]
    threads.each do |t|
      t.report_on_exception = false
      t.join
    rescue StandardError
      nil
    end
    @manual_results = threads[0].value
    threads[1].value
    @legacy_results = threads[2].value
    @after_prepare = inspect_db(@auto_db_url)
  end

  after(:context) do
    drop_temp_database!(@manual_db_name) if @manual_db_name
    drop_temp_database!(@auto_db_name) if @auto_db_name
    drop_temp_database!(@legacy_db_name) if @legacy_db_name
    FileUtils.rm_rf(@temp_dir) if @temp_dir
  end

  it 'does not let a newer upstream schema skip plus migrations, and creates plus tables via zeitenplus:db:migrate' do
    expect(@manual_results.dig(:after_load, :tables)).to be_empty
    expect(@manual_results.dig(:after_load, :plus_versions)).to be_empty
    expect(@manual_results.dig(:after_load, :core_versions)).to include('20261208120000')

    expect(@manual_results.dig(:after_migrate, :tables)).to match_array(plus_tables)
    expect(@manual_results.dig(:after_migrate, :plus_versions)).to match_array(plus_versions)
    expect(@manual_results.dig(:after_migrate, :core_versions) & plus_only_versions).to be_empty
  end

  it 'is idempotent when plus migrations are already recorded in plus_schema_migrations' do
    expect(@manual_results.dig(:after_second, :tables)).to match_array(plus_tables)
    expect(@manual_results.dig(:after_second, :plus_versions)).to match_array(plus_versions)
  end

  it 'runs plus migrations automatically during db:prepare on an empty database, even with a newer upstream schema' do
    expect(@after_prepare[:tables]).to match_array(plus_tables)
    expect(@after_prepare[:plus_versions]).to match_array(plus_versions)
    expect(@after_prepare[:core_versions]).to include('20261208120000')
  end

  it 'reconciles legacy schema_migrations entries into plus_schema_migrations and releases colliding upstream timestamps' do
    expect(@legacy_results[:migrate_prerequisites]).to include('zeitenplus:db:reconcile_legacy_versions')
    expect(@legacy_results[:prepare_prerequisites]).to include('zeitenplus:db:reconcile_legacy_versions')

    expect(@legacy_results.dig(:after_reconcile, :tables)).to match_array(plus_tables)
    expect(@legacy_results.dig(:after_reconcile, :plus_versions)).to match_array(plus_versions)
    expect(@legacy_results.dig(:after_reconcile, :core_versions) & plus_versions).to be_empty

    expect(@legacy_results.dig(:after_migrate, :tables)).to match_array(plus_tables)
    expect(@legacy_results.dig(:after_migrate, :plus_versions)).to match_array(plus_versions)
    expect(@legacy_results.dig(:after_migrate, :core_versions) & plus_versions).to be_empty
  end
end
