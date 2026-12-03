# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'POST /api/plus/v1/tickets/:ticket_id/posts', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end

  before { grant_ticket_access(user: user, project: project) }

  def create_comment(body: 'Thanks for the mail.', refs: nil, private_flag: nil, with_token: token)
    payload = { body: body, format: 'plain' }
    payload[:external_refs] = refs if refs
    payload[:private] = private_flag unless private_flag.nil?

    post("/api/plus/v1/tickets/#{ticket.id}/posts",
         params: payload.to_json,
         headers: plus_auth_headers(with_token).merge('Content-Type' => 'application/json'))
  end

  def post_count
    ActsAsTenant.with_tenant(organisation) { Post.count }
  end

  it 'writes the comment through the core path' do
    expect { create_comment }.to change { post_count }.by(1)

    expect(response).to have_http_status(:created)
    expect(json_body.dig('data', 'body_text')).to include('Thanks for the mail.')
    expect(json_body.dig('data', 'author', 'id')).to eq(user.id)
  end

  it 'stores external refs on the comment' do
    create_comment(refs: [{ kind: 'email_message_id', value: '<in-3@example.test>' }])

    expect(response).to have_http_status(:created)
    post_id = json_body.dig('data', 'id')
    ref = ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::ExternalRef.find_by(kind: 'email_message_id', value: '<in-3@example.test>')
    end

    expect(ref.record_type).to eq('Post')
    expect(ref.record_id).to eq(post_id)
  end

  it 'does not duplicate a re-delivered message id' do
    refs = [{ kind: 'email_message_id', value: '<in-4@example.test>' }]

    create_comment(refs: refs)
    expect(response).to have_http_status(:created)

    create_comment(body: 'The same mail again.', refs: refs)
    expect(response).to have_http_status(:created)

    count = ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::ExternalRef.where(kind: 'email_message_id', value: '<in-4@example.test>').count
    end
    expect(count).to eq(1)
  end

  it 'refuses a malformed ref without writing the comment' do
    expect do
      create_comment(refs: [{ kind: 'email_message_id', value: '' }])
    end.not_to(change { post_count })

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('value_required')
  end

  it 'writes a private comment visible to its author' do
    create_comment(private_flag: true)

    expect(response).to have_http_status(:created)
    expect(json_body.dig('data', 'is_private')).to be(true)
  end

  it 'refuses a read-only token' do
    read_only = create_plus_token(user: user, organisation: organisation)
    create_comment(with_token: read_only)

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
  end

  it 'answers 404 for a ticket outside the token reach' do
    other = create(:organisation)
    other_project = create_plus_project(other)
    other_user = create_plus_actor(organisation: other)
    other_ticket = ActsAsTenant.with_tenant(other) do
      create(:ticket, project: other_project, organisation: other, creator: other_user)
    end

    post "/api/plus/v1/tickets/#{other_ticket.id}/posts",
         params: { body: 'Hello', format: 'plain' }.to_json, headers: headers

    expect(response).to have_http_status(:not_found)
  end
end
