# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'POST /api/plus/mcp', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def tool_names(path = '/api/plus/mcp', request_headers = headers)
    post path, params: rpc('tools/list'), headers: request_headers
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  it 'serves the core tool list, unchanged and in the same order, then the plus tools' do
    core = tool_names('/api/mcp')
    plus = tool_names

    expect(plus.first(core.size)).to eq(core)
    # This token is read-only, so only the reading plus tools follow.
    expect(plus.drop(core.size)).to eq(
      Zeitenplus::Tools::Registry::MCP.reject(&:mutating?).map(&:tool_name)
    )
  end

  it 'offers move_ticket to a writing token and hides it from a read-only one' do
    expect(tool_names).not_to include('move_ticket')

    writing_token = create_plus_token(user: user, organisation: organisation, read_only: false)
    write_headers = plus_auth_headers(writing_token).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/list'), headers: write_headers

    expect(json_body.dig('result', 'tools').map { |t| t['name'] }).to include('move_ticket')
  end

  it 'keeps the core server name' do
    post '/api/plus/mcp', params: rpc('initialize', {
                                        protocolVersion: '2025-06-18',
                                        capabilities: {},
                                        clientInfo: { name: 'spec', version: '1' }
                                      }), headers: headers

    expect(json_body.dig('result', 'serverInfo', 'name')).to eq(Mcp::Dispatcher::SERVER_NAME)
  end

  it 'appends a plus tool after every core tool' do
    fake = Class.new(Zeitenplus::Tools::Base) do
      def self.tool_name = 'plus_spec_tool'
      def self.foreign_text = nil
      def self.description = 'A tool that exists only in this spec.'
      def self.input_schema = { type: 'object', properties: {} }
      def self.execute(*, **) = ::Lalabase::Tools::Result.new(content: 'ok')
    end

    stub_const('Zeitenplus::Tools::Registry::MCP', [fake])

    expect(tool_names.last).to eq('plus_spec_tool')
    expect(tool_names.first).to eq(tool_names('/api/mcp').first)
  end

  it 'hides a mutating plus tool from a read-only token' do
    fake = Class.new(Zeitenplus::Tools::Base) do
      def self.tool_name = 'plus_spec_write'
      def self.foreign_text = nil
      def self.description = 'A write that exists only in this spec.'
      def self.input_schema = { type: 'object', properties: {} }
      def self.mutating? = true
      def self.execute(*, **) = ::Lalabase::Tools::Result.new(content: 'ok')
    end

    stub_const('Zeitenplus::Tools::Registry::MCP', [fake])

    expect(tool_names).not_to include('plus_spec_write')

    writing_token = create_plus_token(user: user, organisation: organisation, read_only: false)
    write_headers = plus_auth_headers(writing_token).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/list'), headers: write_headers

    expect(json_body.dig('result', 'tools').map { |t| t['name'] }).to include('plus_spec_write')
  end

  it 'hides an admin tool from a token without the plus admin permission' do
    fake = Class.new(Zeitenplus::Tools::Base) do
      def self.tool_name = 'plus_spec_admin'
      def self.foreign_text = nil
      def self.description = 'An admin tool that exists only in this spec.'
      def self.input_schema = { type: 'object', properties: {} }
      def self.admin? = true
      def self.execute(*, **) = ::Lalabase::Tools::Result.new(content: 'ok')
    end

    stub_const('Zeitenplus::Tools::Registry::MCP', [fake])

    expect(tool_names).not_to include('plus_spec_admin')
  end
end
