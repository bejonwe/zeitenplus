# frozen_string_literal: true

require_relative '../../../engine_helper'

# MCP+ set_ticket_tags (R4 §1): the shared tag rule behind a token, addressed by
# ticket_id or by project_id and number. Pinned: the tool list hides it from a
# read-only token, a write token changes the tags, an unusable name is refused
# and a ticket out of reach reads like a missing one.
RSpec.describe 'MCP+ set_ticket_tags', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, title: 'Login bricht ab')
    end
  end
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:project_permission, user: user, project: project, tickets_access: :read_write)
    end
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def call_tool(pat, arguments)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/call', { name: 'set_ticket_tags', arguments: arguments }),
                          headers: headers
    expect(response).to have_http_status(:ok)
    JSON.parse(response.body).fetch('result')
  end

  def listed_tools(pat)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/list'), headers: headers
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  def text_of(result)
    result.dig('content', 0, 'text')
  end

  it 'is listed for a writing token and hidden from a read-only token' do
    expect(listed_tools(write_token)).to include('set_ticket_tags')
    expect(listed_tools(read_token)).not_to include('set_ticket_tags')
  end

  it 'adds and removes tags by ticket_id' do
    in_org { ticket.tag_list = ['alpha'] }

    result = call_tool(write_token, { ticket_id: ticket.id, add: ['Beta'], remove: ['alpha'] })

    expect(result['isError']).to be(false)
    expect(JSON.parse(text_of(result))).to eq(
      'id' => ticket.id, 'number' => ticket.number, 'title' => 'Login bricht ab', 'tags' => ['beta']
    )
    in_org { expect(ticket.reload.tag_list).to eq(['beta']) }
  end

  it 'addresses the ticket by project_id and number' do
    result = call_tool(write_token, { project_id: project.id, number: "##{ticket.number}", add: ['gamma'] })

    expect(result['isError']).to be(false)
    expect(JSON.parse(text_of(result))['tags']).to eq(['gamma'])
  end

  it 'refuses an invalid name and writes nothing' do
    result = call_tool(write_token, { ticket_id: ticket.id, add: ['kst, acme'] })

    expect(result['isError']).to be(true)
    expect(result.dig('_meta', 'lalabase/code')).to eq('refused')
    expect(result.dig('_meta', 'lalabase/reason')).to eq('tag_invalid')
    in_org { expect(ticket.reload.tag_list).to be_empty }
  end

  it 'reads a foreign ticket as missing' do
    other = create(:organisation)
    foreign = ActsAsTenant.with_tenant(other) do
      other_project = create(:project, organisation: other)
      create(:ticket, project: other_project, organisation: other, creator: create(:user))
    end

    result = call_tool(write_token, { ticket_id: foreign.id, add: ['geheim'] })

    expect(result['isError']).to be(false)
    expect(text_of(result)).to eq('No ticket found.')
    expect(result.dig('_meta', 'lalabase/kind')).to eq('empty')
    ActsAsTenant.with_tenant(other) { expect(foreign.reload.tag_list).to be_empty }
  end
end
