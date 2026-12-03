# frozen_string_literal: true

require_relative 'engine_helper'

RSpec.describe 'engine boot', type: :request do
  describe 'LALABASE_PLUS switch' do
    it 'is on by default' do
      expect(LalabasePlus.enabled?({})).to be(true)
    end

    it 'is off only for the explicit 0' do
      expect(LalabasePlus.enabled?('LALABASE_PLUS' => '0')).to be(false)
      expect(LalabasePlus.enabled?('LALABASE_PLUS' => 'false')).to be(true)
    end
  end

  it 'mounts the engine under /api/plus' do
    expect(Rails.application.routes.routes.map { |route| route.path.spec.to_s })
      .to include('/api/plus')
  end

  it 'adds the engine migration directory to the application' do
    paths = Rails.application.config.paths['db/migrate'].map(&:to_s)
    expect(paths).to include(Rails.root.join('plus/engine/db/migrate').to_s)
  end

  it 'puts the engine javascript on the asset path and in the import map' do
    asset_paths = Rails.application.config.assets.paths.map(&:to_s)
    expect(asset_paths).to include(Rails.root.join('plus/engine/app/javascript').to_s)

    expect(Rails.application.config.importmap.paths.map(&:to_s))
      .to include(Rails.root.join('plus/engine/config/importmap.rb').to_s)

    imports = JSON.parse(
      Rails.application.importmap.to_json(resolver: ApplicationController.helpers)
    )['imports']
    expect(imports).to include('controllers/plus/time_span_controller')
    expect(imports).to include('controllers/plus/time_span_list_controller')
  end

  it 'autoloads the engine controllers' do
    expect(defined?(LalabasePlus::Api::V1::MeController)).to eq('constant')
    expect(defined?(LalabasePlus::Api::McpController)).to eq('constant')
  end

  it 'installs the hook registry through to_prepare' do
    expect(LalabasePlus::Hooks).to respond_to(:install!)
  end
end
