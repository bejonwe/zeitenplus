# frozen_string_literal: true

require_relative '../../../engine_helper'

# POST /api/plus/v1/tickets/:id/tags (R4 §1): add/remove tag names on one
# ticket through the shared LalabasePlus::Tickets::TagChange rule.
#
# Pinned here: the answer shape, idempotency, an unusable name writing nothing,
# the token's reach and project limit (404, never 403) and the read-only gate.
RSpec.describe 'POST /api/plus/v1/tickets/:id/tags', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:other_project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, title: 'Login bricht ab')
    end
  end
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:project_permission, user: user, project: project, tickets_access: :read_write)
      create(:project_permission, user: user, project: other_project, tickets_access: :read_write)
    end
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def post_tags(body, ticket_id: ticket.id, pat: token)
    headers = plus_auth_headers(pat).merge('Content-Type' => 'application/json')
    post "/api/plus/v1/tickets/#{ticket_id}/tags", params: body.to_json, headers: headers
  end

  it 'adds a tag and answers the ticket with its tags' do
    post_tags({ add: ['KST ACME'] })

    expect(response).to have_http_status(:ok)
    expect(json_body['data']).to eq(
      'id' => ticket.id, 'number' => ticket.number, 'title' => 'Login bricht ab',
      'tags' => ['kst acme']
    )
    in_org do
      expect(ticket.reload.tag_list).to eq(['kst acme'])
      expect(Tag.where(name: 'kst acme', organisation: organisation)).to exist
    end
  end

  it 'removes a tag and leaves the others' do
    in_org { ticket.tag_list = %w[alpha beta] }

    post_tags({ remove: ['alpha'] })

    expect(response).to have_http_status(:ok)
    expect(json_body.dig('data', 'tags')).to eq(['beta'])
  end

  it 'is idempotent: the same call twice answers the same and adds the tag once' do
    post_tags({ add: ['kst acme'] })
    first = json_body['data']

    post_tags({ add: ['kst acme'] })

    expect(response).to have_http_status(:ok)
    expect(json_body['data']).to eq(first)
    expect(in_org { Tagging.where(taggable: ticket).count }).to eq(1)
  end

  it 'refuses an invalid name with 422 and writes nothing at all' do
    post_tags({ add: ['fine', 'kst, acme'] })

    expect(response).to have_http_status(:unprocessable_content)
    expect(json_body['error']).to eq('tag_invalid')
    expect(json_body['code']).to eq('refused')
    expect(json_body['reason']).to eq('tag_invalid')
    in_org do
      expect(ticket.reload.tag_list).to be_empty
      expect(Tag.count).to eq(0)
    end
  end

  it 'answers 404 for a ticket of another organisation' do
    foreign = ActsAsTenant.with_tenant(other_organisation) do
      foreign_project = create(:project, organisation: other_organisation)
      create(:ticket, project: foreign_project, organisation: other_organisation, creator: create(:user))
    end

    post_tags({ add: ['geheim'] }, ticket_id: foreign.id)

    expect(response).to have_http_status(:not_found)
    ActsAsTenant.with_tenant(other_organisation) { expect(foreign.reload.tag_list).to be_empty }
  end

  it 'answers 404 for a ticket outside a project-limited token' do
    limited = create_plus_token(user: user, organisation: organisation, read_only: false,
                                project_scopes: { organisation => [other_project] })

    post_tags({ add: ['geheim'] }, pat: limited)

    expect(response).to have_http_status(:not_found)
    in_org { expect(ticket.reload.tag_list).to be_empty }
  end

  it 'refuses a read-only token with 403 and writes nothing' do
    read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

    post_tags({ add: ['geheim'] }, pat: read_only)

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
    in_org { expect(ticket.reload.tag_list).to be_empty }
  end
end
