# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'R9 organisation admin writes', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(write_token) }

  def create_device_token(user:)
    pat = build(:personal_access_token, user: user, kind: 'app_session', all_organisations: true,
                                        read_only: false)
    pat.token_hash = nil
    pat.token_prefix = nil
    pat.generate_token!
    pat
  end

  describe Zeitenplus::Permissions do
    it 'is false without a token' do
      expect(described_class.admin_writes?(nil)).to be(false)
    end

    it 'is false for a read-only token even with a grant row' do
      read_only = create_plus_token(user: user, organisation: organisation)
      Zeitenplus::TokenPermission.create!(personal_access_token: read_only, admin_writes: true)

      expect(described_class.admin_writes?(read_only)).to be(false)
    end

    it 'is false for a device token' do
      device = create_device_token(user: user)
      permission = Zeitenplus::TokenPermission.new(personal_access_token: device, admin_writes: true)

      expect(permission).not_to be_valid
      expect(described_class.admin_writes?(device)).to be(false)
    end

    it 'is true after the grant and false again after the revoke' do
      expect(described_class.admin_writes?(write_token)).to be(false)

      described_class.grant_admin!(write_token)
      expect(described_class.admin_writes?(write_token)).to be(true)

      described_class.revoke_admin!(write_token)
      expect(described_class.admin_writes?(write_token)).to be(false)
    end
  end

  it 'reports the permission on /api/plus/v1/me' do
    get '/api/plus/v1/me', headers: headers
    expect(json_body.dig('data', 'admin_writes')).to be(false)

    Zeitenplus::Permissions.grant_admin!(write_token)

    get '/api/plus/v1/me', headers: headers
    expect(json_body.dig('data', 'admin_writes')).to be(true)
  end

  it 'refuses an app session token a grant' do
    device = create_device_token(user: user)

    expect { Zeitenplus::Permissions.grant_admin!(device) }.to raise_error(ArgumentError)
  end

  describe 'MCP+ tool list' do
    let(:admin_tool) do
      Class.new(Zeitenplus::Tools::Base) do
        def self.tool_name = 'plus_spec_admin_tool'
        def self.foreign_text = nil
        def self.description = 'An admin tool that exists only in this spec.'
        def self.input_schema = { type: 'object', properties: {} }
        def self.admin? = true
        def self.mutating? = true
        def self.execute(*, **) = ::Lalabase::Tools::Result.new(content: 'ok')
      end
    end

    def listed_names(token)
      post '/api/plus/mcp',
           params: { jsonrpc: '2.0', id: 1, method: 'tools/list', params: {} }.to_json,
           headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')
      json_body.dig('result', 'tools').map { |tool| tool['name'] }
    end

    before { stub_const('Zeitenplus::Tools::Registry::MCP', [admin_tool]) }

    it 'is not listed without the grant, listed with it, gone again after the revoke' do
      expect(listed_names(write_token)).not_to include('plus_spec_admin_tool')

      Zeitenplus::Permissions.grant_admin!(write_token)
      expect(listed_names(write_token)).to include('plus_spec_admin_tool')

      Zeitenplus::Permissions.revoke_admin!(write_token)
      expect(listed_names(write_token)).not_to include('plus_spec_admin_tool')
    end
  end
end
