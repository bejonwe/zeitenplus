# frozen_string_literal: true

require_relative '../../../engine_helper'

# MCP+ list_subtasks: project-scoped read tool sharing Zeitenplus::Tickets::SubtasksListing
# with GET /api/plus/v1/tickets/:id/subtasks.
RSpec.describe 'MCP+ list_subtasks', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:status_options) do
    [
      { 'value' => 'open', 'labels' => { 'de' => 'Offen', 'en' => 'Open' },
        'color' => '#3B82F6', 'system_functions' => ['is_open'] },
      { 'value' => 'done', 'labels' => { 'de' => 'Erledigt', 'en' => 'Done' },
        'color' => '#10B981', 'system_functions' => ['is_completed'] }
    ]
  end
  let!(:status_definition) { create_status_definition(project, options: status_options) }
  let(:read_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }

  before { grant_ticket_access(user: user, project: project) }

  after { ActsAsTenant.current_tenant = nil }

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def listed_tools(pat)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/list'), headers: headers
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(pat, arguments)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post '/api/plus/mcp', params: rpc('tools/call', { name: 'list_subtasks', arguments: arguments }),
                          headers: headers
    expect(response).to have_http_status(:ok)
    json_body.fetch('result')
  end

  def payload(result)
    JSON.parse(result.dig('content', 0, 'text'))
  end

  it 'is appended after the earlier plus tools and listed last for both read-only and write tokens' do
    registry = Zeitenplus::Tools::Registry::MCP
    expect(registry.index(Zeitenplus::Tools::ListSubtasks)).to eq(registry.index(Zeitenplus::Tools::CreateTimeSessionPlus) + 1)
    expect(listed_tools(read_token).last).to eq('list_subtasks')
    expect(listed_tools(write_token).last).to eq('list_subtasks')
  end

  it 'lists direct sub-tasks by ticket_id or number, matching REST+ output' do
    root = create_plus_ticket(project: project, creator: user, title: 'Root')
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent', parent: root)
    child1 = create_plus_ticket(project: project, creator: user, title: 'First child', parent: parent,
                                custom_attributes: { 'status' => 'done' })
    child2 = create_plus_ticket(project: project, creator: user, title: 'Second child', parent: parent,
                                custom_attributes: { 'status' => 'open' })
    create_plus_ticket(project: project, creator: user, title: 'Grandchild', parent: child1)

    get "/api/plus/v1/tickets/#{parent.id}/subtasks", headers: plus_auth_headers(read_token)
    rest_body = json_body

    by_id = call_tool(read_token, { project_id: project.id, ticket_id: parent.id })
    by_number = call_tool(write_token, { project_id: project.id, number: "##{parent.number}" })
    by_plain_number = call_tool(read_token, { project_id: project.id, number: parent.number.to_s })
    # ticket_id wins over number when both are given
    id_wins = call_tool(read_token, { project_id: project.id, ticket_id: parent.id, number: "##{root.number}" })

    [by_id, by_number, by_plain_number, id_wins].each do |result|
      expect(result['isError']).to be(false)
      expect(payload(result)).to eq(rest_body)
      expect(payload(result)['data'].map { |row| row['id'] }).to eq([child1.id, child2.id])
    end
  end

  it 'supports page and per_page pagination' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
    children = Array.new(3) do |idx|
      create_plus_ticket(project: project, creator: user, title: "Child #{idx + 1}", parent: parent)
    end

    result = call_tool(read_token, { project_id: project.id, ticket_id: parent.id, page: 2, per_page: 2 })

    expect(result['isError']).to be(false)
    body = payload(result)
    expect(body['data'].map { |row| row['id'] }).to eq([children[2].id])
    expect(body['meta']).to include('page' => 2, 'per_page' => 2, 'total' => 3)
  end

  it 'refuses invalid arguments and invalid paging as invalid_input' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')

    bad_calls = [
      { project_id: project.id, ticket_id: parent.id, extra: 'nope' },
      { project_id: project.id },
      { project_id: project.id, ticket_id: 'not-a-uuid' },
      { project_id: project.id, number: 'abc' },
      { project_id: project.id, ticket_id: parent.id, page: ListPaging::MAX_PAGE + 1 }
    ]

    Prosopite.pause do
      bad_calls.each do |args|
        result = call_tool(read_token, args)
        expect(result['isError']).to be(true)
        expect(result.dig('_meta', 'lalabase/code')).to eq('invalid_input')
      end
    end
  end

  it 'returns an identical empty result for missing, sibling-project, foreign-org, and unreadable tickets' do
    sibling_project = create_plus_project(organisation)
    sibling_ticket = create_plus_ticket(project: sibling_project, creator: user)
    foreign_project = create_plus_project(other_organisation)
    foreign_ticket = create_plus_ticket(project: foreign_project,
                                        creator: create_plus_actor(organisation: other_organisation))

    # Project reachable via notes, tickets not readable -> must still answer empty, never forbidden
    no_tickets_user = create_plus_actor(organisation: organisation)
    ActsAsTenant.with_tenant(organisation) do
      create(:project_permission, user: no_tickets_user, project: project, notes_access: :read_only)
    end
    no_tickets_token = create_plus_token(user: no_tickets_user, organisation: organisation)
    hidden_ticket = create_plus_ticket(project: project, creator: user)

    results = Prosopite.pause do
      [
        call_tool(read_token, { project_id: project.id, ticket_id: SecureRandom.uuid }),
        call_tool(read_token, { project_id: project.id, ticket_id: sibling_ticket.id }),
        call_tool(read_token, { project_id: project.id, ticket_id: foreign_ticket.id }),
        call_tool(no_tickets_token, { project_id: project.id, ticket_id: hidden_ticket.id }),
        call_tool(no_tickets_token, { project_id: project.id, number: "##{hidden_ticket.number}" })
      ]
    end

    results.each do |result|
      expect(result['isError']).to be(false)
      expect(result.dig('_meta', 'lalabase/kind')).to eq('empty')
      expect(result.dig('content', 0, 'text')).to eq('No ticket found.')
    end
  end

  it 'returns not_found when project_id is outside token reach or in another organisation' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
    sibling_project = create_plus_project(organisation)
    limited_token = create_plus_project_token(user: user, organisation: organisation, projects: [sibling_project])
    foreign_project = create_plus_project(other_organisation)

    [
      call_tool(limited_token, { project_id: project.id, ticket_id: parent.id }),
      call_tool(read_token, { project_id: foreign_project.id, ticket_id: parent.id })
    ].each do |result|
      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('not_found')
    end
  end
end
