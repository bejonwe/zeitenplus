# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'POST /api/plus/v1/posts/:post_id/attachments', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:author) { create_plus_actor(organisation: organisation) }
  let(:stranger) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: author, organisation: organisation, read_only: false) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: author)
    end
  end
  let(:comment) do
    ActsAsTenant.with_tenant(organisation) do
      create(:post, ticket: ticket, user: author, organisation: organisation)
    end
  end
  let(:upload) { fixture_file_upload('spec/fixtures/files/test_file.txt', 'text/plain') }

  before do
    grant_ticket_access(user: author, project: project)
    grant_ticket_access(user: stranger, project: project)
  end

  def attach(file: upload, with_token: token)
    post "/api/plus/v1/posts/#{comment.id}/attachments", params: { file: file },
                                                         headers: plus_auth_headers(with_token)
  end

  it 'attaches the file and enqueues the processing job' do
    allow(PostDocumentProcessingJob).to receive(:perform_later)

    attach

    expect(response).to have_http_status(:created)
    expect(json_body.dig('data', 'filename')).to eq('test_file.txt')
    expect(json_body.dig('data', 'content_type')).to eq('text/plain')
    expect(json_body.dig('data', 'id')).to be_present
    expect(PostDocumentProcessingJob).to have_received(:perform_later).once
  end

  it 'refuses a file above the web upload ceiling' do
    stub_const('DirectUploadsGuard::MAX_BYTE_SIZE', 10)

    attach

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('file_too_large')
  end

  it 'applies the demo content-type list' do
    allow(Lalabase::Demo).to receive(:enabled?).and_return(true)

    attach

    expect(response).to have_http_status(:unprocessable_entity)
    expect(json_body['code']).to eq('file_type_not_allowed')
  end

  it 'refuses a token that cannot read the private comment' do
    private_comment = ActsAsTenant.with_tenant(organisation) do
      create(:post, ticket: ticket, user: author, organisation: organisation,
                    is_private: true, visible_to_user: author)
    end
    stranger_token = create_plus_token(user: stranger, organisation: organisation, read_only: false)

    post "/api/plus/v1/posts/#{private_comment.id}/attachments", params: { file: upload },
                                                                 headers: plus_auth_headers(stranger_token)

    expect(response).to have_http_status(:not_found)
  end

  it 'refuses a read-only token' do
    read_only = create_plus_token(user: author, organisation: organisation)
    attach(with_token: read_only)

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
  end
end
