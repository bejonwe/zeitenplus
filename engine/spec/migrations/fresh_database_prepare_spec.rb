# frozen_string_literal: true

require_relative '../engine_helper'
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
# via `lalabase_plus:db:migrate` (and enhancing `db:prepare`) keeps both fresh
# installs and existing production databases working.
RSpec.describe 'fresh database migration isolation', :real_transactions do
  let(:plus_tables) do
    %w[
      plus_token_permissions
      plus_external_refs
      plus_email_routing_rules
      plus_time_session_spans
    ]
  end

  let(:plus_versions) do
    %w[
      20261203120000
      20261203120100
      20261203120200
      20261203130000
    ]
  end

  let(:temp_db_name) { "lalabase_plus_prepare_spec_#{Process.pid}" }
  let(:temp_dir) { Dir.mktmpdir('lalabase_plus_schema') }
  let(:temp_db_url) { database_url_for(temp_db_name) }

  before do
    recreate_temp_database!
  end

  after do
    drop_temp_database!
    FileUtils.rm_rf(temp_dir)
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

  def recreate_temp_database!
    drop_temp_database!
    ActiveRecord::Base.connection.execute("CREATE DATABASE \"#{temp_db_name}\"")
  end

  def drop_temp_database!
    ActiveRecord::Base.connection.execute("DROP DATABASE IF EXISTS \"#{temp_db_name}\" WITH (FORCE)")
  end

  def write_future_schema!
    schema_path = File.join(temp_dir, 'schema.rb')
    content = File.read(Rails.root.join('db/schema.rb'))
    rewritten = content.sub(/define\(version:\s*[\d_]+\)/, 'define(version: 2099_01_01_000000)')
    raise 'Could not rewrite schema version' unless rewritten.include?('2099_01_01_000000')

    File.write(schema_path, rewritten)
    schema_path
  end

  def run_rails!(args, env_overrides = {})
    env = {
      'DATABASE_URL' => temp_db_url,
      'RAILS_ENV' => 'test'
    }.merge(env_overrides)
    output, status = Open3.capture2e(env, 'bundle', 'exec', 'rails', *args, chdir: Rails.root.to_s)
    raise "rails #{args.join(' ')} failed (exit #{status.exitstatus}):\n#{output}" unless status.success?

    output
  end

  def inspect_temp_db
    conn = PG.connect(temp_db_url)
    tables = conn.exec_params(
      'SELECT table_name FROM information_schema.tables WHERE table_schema = $1',
      ['public']
    ).column_values(0)
    versions = conn.exec('SELECT version FROM schema_migrations').column_values(0).map(&:to_s)
    { tables: plus_tables & tables, versions: versions }
  ensure
    conn&.close
  end

  it 'does not let a newer upstream schema skip plus migrations, and creates plus tables via lalabase_plus:db:migrate' do
    schema_path = write_future_schema!

    run_rails!(%w[db:schema:load], 'SCHEMA' => schema_path)
    after_load = inspect_temp_db
    expect(after_load[:tables]).to be_empty
    expect(after_load[:versions] & plus_versions).to be_empty

    run_rails!(%w[lalabase_plus:db:migrate])
    after_migrate = inspect_temp_db
    expect(after_migrate[:tables]).to match_array(plus_tables)
    expect(after_migrate[:versions]).to include(*plus_versions)
  end

  it 'is idempotent when plus migrations are already recorded in schema_migrations (existing production DB)' do
    schema_path = write_future_schema!
    run_rails!(%w[db:schema:load], 'SCHEMA' => schema_path)
    run_rails!(%w[lalabase_plus:db:migrate])

    expect { run_rails!(%w[lalabase_plus:db:migrate]) }.not_to raise_error

    after_second = inspect_temp_db
    expect(after_second[:tables]).to match_array(plus_tables)
    expect(after_second[:versions]).to include(*plus_versions)
  end

  it 'runs plus migrations automatically during db:prepare on an empty database, even with a newer upstream schema' do
    schema_path = write_future_schema!

    run_rails!(%w[db:prepare], 'SCHEMA' => schema_path)

    after_prepare = inspect_temp_db
    expect(after_prepare[:tables]).to match_array(plus_tables)
    expect(after_prepare[:versions]).to include(*plus_versions)
  end
end
