# frozen_string_literal: true

require_relative 'engine_helper'

RSpec.describe 'engine boot', type: :request do
  describe 'ZEITENPLUS switch' do
    it 'is on by default' do
      expect(Zeitenplus.enabled?({})).to be(true)
    end

    it 'is off only for the explicit 0' do
      expect(Zeitenplus.enabled?('ZEITENPLUS' => '0')).to be(false)
      expect(Zeitenplus.enabled?('ZEITENPLUS' => 'false')).to be(true)
    end
  end

  it 'mounts the engine under /api/plus and the worklog route under /org/' do
    paths = Rails.application.routes.routes.map { |route| route.path.spec.to_s }
    expect(paths).to include('/api/plus')
    expect(paths).to include('/org/:organisation_id/zeiten-plus(.:format)')
  end

  it 'registers Devise Warden user serializers and engine routes after route load' do
    Rails.application.reload_routes_unless_loaded

    expect(Warden::SessionSerializer.method_defined?(:user_serialize)).to be(true)
    expect(Zeitenplus::Engine.routes.routes).not_to be_empty
  end

  it 'keeps the engine migration directory out of core db/migrate paths and provides its own context' do
    paths = Rails.application.config.paths['db/migrate'].map(&:to_s)
    engine_migrate = Zeitenplus::Engine.root.join('db/migrate').to_s
    expect(paths).not_to include(engine_migrate)
    expect(paths).not_to include(Rails.root.join('plus/engine/db/migrate').to_s)
    expect(Zeitenplus::Boot.migration_paths).to include(engine_migrate)
    expect(Zeitenplus::Boot.schema_migration.table_name).to eq('plus_schema_migrations')
    expect(Zeitenplus::Boot.migration_context.schema_migration.table_name).to eq('plus_schema_migrations')
  end

  it 'puts the engine javascript on the asset path and in the import map' do
    asset_paths = Rails.application.config.assets.paths.map(&:to_s)
    expect(asset_paths).to include(Zeitenplus::Engine.root.join('app/javascript').to_s)

    expect(Rails.application.config.importmap.paths.map(&:to_s))
      .to include(Zeitenplus::Engine.root.join('config/importmap.rb').to_s)

    imports = JSON.parse(
      Rails.application.importmap.to_json(resolver: ApplicationController.helpers)
    )['imports']
    expect(imports).to include('controllers/plus/time_span_controller')
    expect(imports).to include('controllers/plus/time_span_list_controller')
    expect(imports).to include('controllers/plus/active_timer_controller')
    expect(imports).to include('controllers/plus/navigation_controller')
    expect(imports).to include('controllers/plus/worklog_controller')
    expect(imports).to include('zeitenplus/time_entry_math')
    expect(imports).to include('zeitenplus/time_entry_i18n')
    expect(imports).to include('zeitenplus/time_entry_styles')
  end

  it 'puts the engine stylesheets on the asset path and precompile list' do
    asset_paths = Rails.application.config.assets.paths.map(&:to_s)
    expect(asset_paths).to include(Zeitenplus::Engine.root.join('app/assets/stylesheets').to_s)
    expect(Rails.application.config.assets.precompile).to include('zeitenplus/worklog.css')
  end

  it 'autoloads the engine controllers' do
    expect(defined?(Zeitenplus::Api::V1::MeController)).to eq('constant')
    expect(defined?(Zeitenplus::Api::McpController)).to eq('constant')
    expect(defined?(Zeitenplus::WorklogController)).to eq('constant')
  end

  it 'installs the hook registry through to_prepare' do
    expect(Zeitenplus::Hooks).to respond_to(:install!)
  end
end
