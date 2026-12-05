# frozen_string_literal: true

require_relative '../../../engine_helper'

# GET /api/plus/v1/tickets/:id/subtasks: direct sub-tasks ordered by number,
# per-child nested counts, parent progress, ancestor trail, pagination, and
# reach/policy boundaries (404, never 403).
RSpec.describe 'GET /api/plus/v1/tickets/:id/subtasks', type: :request do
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

  def get_subtasks(ticket_id, pat: read_token, params: {})
    get "/api/plus/v1/tickets/#{ticket_id}/subtasks", params: params, headers: plus_auth_headers(pat)
  end

  it 'returns direct sub-tasks, nested counts, progress, and ancestors' do
    root = create_plus_ticket(project: project, creator: user, title: 'Root')
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent', parent: root)
    child1 = create_plus_ticket(project: project, creator: user, title: 'First child', parent: parent,
                                custom_attributes: { 'status' => 'done' })
    child2 = create_plus_ticket(project: project, creator: user, title: 'Second child', parent: parent,
                                custom_attributes: { 'status' => 'open' })
    create_plus_ticket(project: project, creator: user, title: 'Grandchild', parent: child1,
                       custom_attributes: { 'status' => 'done' })

    get_subtasks(parent.id, pat: read_token)

    expect(response).to have_http_status(:ok)
    expect(json_body['data'].map { |row| row['id'] }).to eq([child1.id, child2.id])
    expect(json_body['data'].first['subtasks']).to eq('done' => 1, 'total' => 1)
    expect(json_body['data'].second['subtasks']).to eq('done' => 0, 'total' => 0)
    expect(json_body['meta']).to eq(
      'ticket' => { 'id' => parent.id, 'number' => parent.number, 'title' => 'Parent', 'parent_id' => root.id },
      'ancestors' => [{ 'id' => root.id, 'number' => root.number, 'project_id' => project.id }],
      'progress' => { 'done' => 1, 'total' => 2, 'percent' => 50 },
      'page' => 1,
      'per_page' => 25,
      'total' => 2
    )
  end

  it 'also allows write tokens to list sub-tasks' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
    child = create_plus_ticket(project: project, creator: user, title: 'Child', parent: parent)

    get_subtasks(parent.id, pat: write_token)

    expect(response).to have_http_status(:ok)
    expect(json_body['data'].map { |row| row['id'] }).to eq([child.id])
  end

  it 'returns an empty list and zeroed progress for a childless ticket' do
    ticket = create_plus_ticket(project: project, creator: user, title: 'Leaf')

    get_subtasks(ticket.id)

    expect(response).to have_http_status(:ok)
    expect(json_body['data']).to eq([])
    expect(json_body.dig('meta', 'progress')).to eq('done' => 0, 'total' => 0, 'percent' => 0)
    expect(json_body.dig('meta', 'total')).to eq(0)
  end

  it 'paginates sub-tasks' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
    children = Array.new(3) do |idx|
      create_plus_ticket(project: project, creator: user, title: "Child #{idx + 1}", parent: parent)
    end

    get_subtasks(parent.id, params: { page: 2, per_page: 2 })
    expect(response).to have_http_status(:ok)
    expect(json_body['data'].map { |row| row['id'] }).to eq([children[2].id])
    expect(json_body['meta']).to include('page' => 2, 'per_page' => 2, 'total' => 3)
  end

  it 'rejects invalid paging as 400 invalid_input' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Parent')

    get_subtasks(parent.id, params: { page: ListPaging::MAX_PAGE + 1 })
    expect(response).to have_http_status(:bad_request)
    expect(json_body['code']).to eq('invalid_input')
  end

  it 'answers 404 identically for missing, malformed, foreign-org, out-of-reach, and unreadable tickets' do
    parent = create_plus_ticket(project: project, creator: user, title: 'Reachable')
    other_project = create_plus_project(organisation)
    limited_token = create_plus_project_token(user: user, organisation: organisation, projects: [other_project])

    foreign_project = create_plus_project(other_organisation)
    foreign_ticket = create_plus_ticket(project: foreign_project,
                                        creator: create_plus_actor(organisation: other_organisation))

    no_ticket_user = create_plus_actor(organisation: organisation)
    ActsAsTenant.with_tenant(organisation) do
      create(:project_permission, user: no_ticket_user, project: project, notes_access: :read_only)
    end
    no_ticket_token = create_plus_token(user: no_ticket_user, organisation: organisation)

    answers = Prosopite.pause do
      [
        -> { get_subtasks(SecureRandom.uuid) },
        -> { get_subtasks('not-a-uuid') },
        -> { get_subtasks(foreign_ticket.id) },
        -> { get_subtasks(parent.id, pat: limited_token) },
        -> { get_subtasks(parent.id, pat: no_ticket_token) }
      ].map do |req|
        req.call
        [response.status, json_body]
      end
    end

    expect(answers.uniq.size).to eq(1)
    expect(answers.first[0]).to eq(404)
    expect(answers.first[1]).to include('error' => 'not_found', 'code' => 'not_found')
  end
end
