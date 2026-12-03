# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'GET /api/plus/v1/external_refs', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation) }
  let(:headers) { plus_auth_headers(token) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, number: 42)
    end
  end

  before { grant_ticket_access(user: user, project: project) }

  def get_ref(kind:, value:, auth_token: token)
    get '/api/plus/v1/external_refs', params: { kind: kind, value: value },
                                      headers: plus_auth_headers(auth_token)
  end

  it 'answers the ticket a message id belongs to' do
    ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::ExternalRef.create!(organisation: organisation, record: ticket,
                                        kind: 'email_message_id', value: '<in-1@example.test>')
    end

    get_ref(kind: 'email_message_id', value: '<in-1@example.test>')

    expect(response).to have_http_status(:ok)
    expect(json_body.dig('data', 'kind')).to eq('email_message_id')
    expect(json_body.dig('data', 'record')).to include(
      'type' => 'ticket', 'id' => ticket.id, 'number' => 42,
      'project' => { 'id' => project.id, 'name' => project.name }
    )
  end

  it 'answers the comment and its ticket for a ref stored on a comment' do
    post = ActsAsTenant.with_tenant(organisation) do
      create(:post, ticket: ticket, user: user, organisation: organisation)
    end
    ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::ExternalRef.create!(organisation: organisation, record: post,
                                        kind: 'email_message_id', value: '<in-2@example.test>')
    end

    get_ref(kind: 'email_message_id', value: '<in-2@example.test>')

    expect(response).to have_http_status(:ok)
    expect(json_body.dig('data', 'record')).to include(
      'type' => 'post', 'id' => post.id, 'ticket_id' => ticket.id, 'ticket_number' => 42
    )
  end

  it 'answers 404 for a value the token cannot reach' do
    other = create(:organisation)
    ActsAsTenant.with_tenant(other) do
      other_project = create_plus_project(other)
      other_ticket = create(:ticket, project: other_project, organisation: other, creator: user)
      LalabasePlus::ExternalRef.create!(organisation: other, record: other_ticket,
                                        kind: 'email_message_id', value: '<foreign@example.test>')
    end

    get_ref(kind: 'email_message_id', value: '<foreign@example.test>')

    expect(response).to have_http_status(:not_found)
  end

  it 'answers 404 for a ref whose project is outside a project-limited token' do
    other_project = create_plus_project(organisation)
    other_ticket = ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: other_project, organisation: organisation, creator: user)
    end
    ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::ExternalRef.create!(organisation: organisation, record: other_ticket,
                                        kind: 'email_message_id', value: '<limited@example.test>')
    end

    limited = create_plus_token(user: user, organisation: organisation,
                                project_scopes: { organisation => [project] })
    get_ref(kind: 'email_message_id', value: '<limited@example.test>', auth_token: limited)

    expect(response).to have_http_status(:not_found)
  end

  it 'answers 400 without kind and value' do
    get '/api/plus/v1/external_refs', headers: headers

    expect(response).to have_http_status(:bad_request)
    expect(json_body['code']).to eq('invalid_input')
  end
end
