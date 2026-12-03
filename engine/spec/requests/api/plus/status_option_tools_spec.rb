# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'MCP+ status option tools surface', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_admin(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let!(:definition) { create_status_definition(project) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def tool_names(auth_headers = headers, path = '/api/plus/mcp')
    post path, params: rpc('tools/list'), headers: auth_headers
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  it 'appends both tools after every core tool for a granted token' do
    LalabasePlus::Permissions.grant_admin!(token)

    names = tool_names
    core = tool_names(headers, '/api/mcp')

    expect(names.first(core.size)).to eq(core)
    expect(names.drop(core.size)).to include('upsert_status_option', 'merge_status_option')
  end

  it 'hides them from a token without the admin grant' do
    expect(tool_names).not_to include('upsert_status_option', 'merge_status_option')
  end

  it 'hides them from a read-only token even after a grant' do
    LalabasePlus::Permissions.grant_admin!(token)
    read_only = create_plus_token(user: user, organisation: organisation)
    LalabasePlus::Permissions.grant_admin!(read_only)

    expect(tool_names(plus_auth_headers(read_only).merge('Content-Type' => 'application/json')))
      .not_to include('upsert_status_option', 'merge_status_option')
  end

  it 'calls upsert_status_option through MCP+' do
    LalabasePlus::Permissions.grant_admin!(token)

    post '/api/plus/mcp',
         params: rpc('tools/call', { name: 'upsert_status_option',
                                     arguments: { project_id: project.id, value: 'waiting',
                                                  color: '#f59e0b', system_functions: ['is_open'] } }),
         headers: headers

    expect(json_body.dig('result', 'isError')).to be_falsey
    body = JSON.parse(json_body.dig('result', 'content', 0, 'text'))
    expect(body.dig('option', 'value')).to eq('waiting')
  end
end
