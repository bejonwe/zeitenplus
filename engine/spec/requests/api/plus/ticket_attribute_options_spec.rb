# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'R3 status options API', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_admin(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let!(:definition) { create_status_definition(project) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token) }
  let(:base) { "/api/plus/v1/projects/#{project.id}/ticket_attribute_definitions" }

  before { LalabasePlus::Permissions.grant_admin!(token) }

  def post_option(payload = {}, definition_id: 'status', request_headers: headers, **fields)
    payload = fields if payload.empty?
    post "#{base}/#{definition_id}/options", params: payload, headers: request_headers
  end

  def patch_option(value, payload, definition_id: 'status')
    patch "#{base}/#{definition_id}/options/#{value}", params: payload, headers: headers
  end

  def merge_option(value, into:, definition_id: 'status')
    post "#{base}/#{definition_id}/options/#{value}/merge", params: { into: into }, headers: headers
  end

  def add_waiting
    post_option(value: 'waiting', labels: { 'de' => 'Wartet', 'en' => 'Waiting' },
                color: '#f59e0b', system_functions: ['is_open'])
  end

  def values
    definition.reload.allowed_values.map { |option| option['value'] }
  end

  def create_ticket(status)
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user,
                      custom_attributes: { 'status' => status })
    end
  end

  def core_tool(name, arguments)
    post '/api/mcp',
         params: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                   params: { name: name, arguments: arguments } }.to_json,
         headers: headers.merge('Content-Type' => 'application/json')
  end

  def core_payload
    JSON.parse(json_body.dig('result', 'content', 0, 'text'))
  end

  it 'adds waiting with is_open and the core update_ticket rule then accepts it' do
    add_waiting

    expect(response).to have_http_status(:created)
    data = json_body['data']
    expect(data['created']).to be(true)
    expect(data['option']).to include('value' => 'waiting', 'color' => '#f59e0b',
                                      'system_functions' => ['is_open'])
    expect(values).to include('waiting')

    core_tool('list_tickets', { project_id: project.id })
    expect(core_payload.dig('meta', 'available_statuses')).to include('waiting')

    ticket = create_ticket('new')
    core_tool('update_ticket', { project_id: project.id, ticket_id: ticket.id, status: 'waiting' })

    expect(json_body.dig('result', 'isError')).to be_falsey
    expect(ticket.reload.get_custom_attribute('status')).to eq('waiting')
  end

  it 'updates an existing option through PATCH (definition addressed by id)' do
    patch_option('in_progress', { label: 'Läuft', color: '#111111' }, definition_id: definition.id)

    expect(response).to have_http_status(:ok)
    stored = definition.reload.allowed_values.find { |option| option['value'] == 'in_progress' }
    expect(stored['labels']).to eq('de' => 'Läuft', 'en' => 'Läuft')
    expect(stored['color']).to eq('#111111')
    expect(json_body.dig('data', 'created')).to be(false)
  end

  it 'is idempotent with the same Idempotency-Key' do
    idempotent_headers = headers.merge('Idempotency-Key' => 'add-waiting-spec')

    post_option({ value: 'waiting', system_functions: ['is_open'] }, request_headers: idempotent_headers)
    first_body = response.body
    first_status = response.status

    post_option({ value: 'waiting', system_functions: ['is_open'] }, request_headers: idempotent_headers)

    expect(response.status).to eq(first_status)
    expect(response.body).to eq(first_body)
    expect(values.count('waiting')).to eq(1)
  end

  it 'refuses a system function outside the allowed set' do
    post_option(value: 'waiting', system_functions: ['not_a_function'])

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('invalid_system_function')
    expect(values).not_to include('waiting')
  end

  it 'refuses an invalid colour' do
    post_option(value: 'waiting', color: 'orange')

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('invalid_color')
    expect(values).not_to include('waiting')
  end

  it 'refuses a blank value' do
    post_option(value: '   ')

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('value_invalid')
  end

  it 'refuses renaming a value a ticket still carries (merge-only removal)' do
    add_waiting
    ticket = create_ticket('waiting')

    patch_option('waiting', { value: 'waiting_for_customer' })

    expect(response).to have_http_status(:conflict)
    expect(json_body['code']).to eq('option_in_use')
    expect(values).to include('waiting')
    expect(ticket.reload.get_custom_attribute('status')).to eq('waiting')
  end

  it 'merges one option into another, moving tickets and removing the option' do
    add_waiting
    ticket = create_ticket('waiting')

    merge_option('waiting', into: 'in_progress')

    expect(response).to have_http_status(:ok)
    expect(json_body.dig('data', 'updated_count')).to eq(1)
    expect(ticket.reload.get_custom_attribute('status')).to eq('in_progress')
    expect(values).to include('in_progress')
    expect(values).not_to include('waiting')
  end

  it 'refuses a read-only token before any write' do
    read_only = create_plus_token(user: user, organisation: organisation)
    post_option({ value: 'waiting' }, request_headers: plus_auth_headers(read_only))

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
    expect(values).not_to include('waiting')
  end

  it 'refuses a write token without the R9 admin grant' do
    ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)
    post_option({ value: 'waiting' }, request_headers: plus_auth_headers(ungranted))

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('admin_required')
    expect(values).not_to include('waiting')
  end

  it 'refuses a member without ProjectPolicy#update?' do
    plain_user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: plain_user, organisation: organisation,
                          role: create(:role, organisation: organisation), active: true)
    end
    plain_token = create_plus_token(user: plain_user, organisation: organisation, read_only: false)
    LalabasePlus::Permissions.grant_admin!(plain_token)

    post_option({ value: 'waiting' }, request_headers: plus_auth_headers(plain_token))

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('forbidden')
    expect(values).not_to include('waiting')
  end

  it 'answers 404 for a project outside the token reach' do
    other_org = create(:organisation)
    other_user = create_plus_admin(organisation: other_org)
    other_token = create_plus_token(user: other_user, organisation: other_org, read_only: false)
    LalabasePlus::Permissions.grant_admin!(other_token)

    post_option({ value: 'waiting' }, request_headers: plus_auth_headers(other_token))

    expect(response).to have_http_status(:not_found)
    expect(values).not_to include('waiting')
  end
end
