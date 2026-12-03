# frozen_string_literal: true

require_relative '../../../engine_helper'

# MCP+ create_ticket_plus (R7): the shared CreateWithExtras rule behind a token.
# Pinned: the tool list hides it from a read-only token, a write token creates
# with status/assignees/tags, a refusal writes nothing, an idempotency key
# replays, and a project of another organisation reads as missing.
RSpec.describe 'MCP+ create_ticket_plus', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation) }
  let!(:status_definition) { create_status_definition(project) }
  let(:assignee) { create_plus_actor(organisation: organisation) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }

  before do
    grant_ticket_access(user: user, project: project)
    grant_ticket_access(user: assignee, project: project)
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def call_tool(pat, arguments)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/call', { name: 'create_ticket_plus', arguments: arguments }),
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

  let(:arguments) do
    {
      project_id: project.id,
      title: 'Login bricht ab',
      description: 'Der Login endet mit einem Fehler.',
      summary: 'Kurzfassung',
      status: 'new',
      assignee_ids: ['me', assignee.id],
      tags: ['KST ACME']
    }
  end

  it 'is listed for a writing token and hidden from a read-only token' do
    expect(listed_tools(write_token)).to include('create_ticket_plus')
    expect(listed_tools(read_token)).not_to include('create_ticket_plus')
  end

  it 'creates the ticket with status, assignees and tags' do
    result = call_tool(write_token, arguments)

    expect(result['isError']).to be(false)
    ticket = in_org { Ticket.find_by!(project: project, title: 'Login bricht ab') }
    expect(JSON.parse(text_of(result))).to eq(
      'id' => ticket.id, 'number' => ticket.number, 'title' => 'Login bricht ab', 'status' => 'new',
      'assignees' => [
        { 'id' => assignee.id, 'name' => assignee.display_name },
        { 'id' => user.id, 'name' => user.display_name }
      ].sort_by { |entry| [entry['name'].downcase, entry['id']] },
      'tags' => ['kst acme']
    )
    in_org do
      expect(ticket.custom_attributes['status']).to eq('new')
      expect(ticket.assignees.map(&:id).sort).to eq([user.id, assignee.id].sort)
      expect(ticket.tag_list).to eq(['kst acme'])
    end
  end

  it 'refuses an unknown status and writes nothing' do
    result = call_tool(write_token, arguments.merge(status: 'nicht_erlaubt'))

    expect(result['isError']).to be(true)
    expect(result.dig('_meta', 'lalabase/code')).to eq('refused')
    expect(result.dig('_meta', 'lalabase/reason')).to eq('status_not_allowed')
    in_org { expect(Ticket.count).to eq(0) }
  end

  it 'refuses an invalid tag and writes nothing' do
    result = call_tool(write_token, arguments.merge(tags: ['kst, acme']))

    expect(result['isError']).to be(true)
    expect(result.dig('_meta', 'lalabase/reason')).to eq('tag_invalid')
    in_org { expect(Ticket.count).to eq(0) }
  end

  it 'replays an idempotency key instead of creating twice' do
    first = call_tool(write_token, arguments.merge(idempotency_key: 's3-mcp-1'))
    second = call_tool(write_token, arguments.merge(idempotency_key: 's3-mcp-1'))

    expect(second['isError']).to be(false)
    expect(text_of(second)).to eq(text_of(first))
    in_org { expect(Ticket.count).to eq(1) }
  end

  it 'reads a project of another organisation as missing' do
    foreign_project = create_plus_project(other_organisation)

    result = call_tool(write_token, arguments.merge(project_id: foreign_project.id))

    expect(result['isError']).to be(true)
    expect(result.dig('_meta', 'lalabase/code')).to eq('not_found')
    ActsAsTenant.with_tenant(other_organisation) { expect(Ticket.count).to eq(0) }
  end
end
