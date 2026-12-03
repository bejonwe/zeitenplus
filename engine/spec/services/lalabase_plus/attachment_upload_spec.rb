# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::Posts::AttachmentUpload do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create(:user) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end
  let(:post) do
    ActsAsTenant.with_tenant(organisation) do
      create(:post, ticket: ticket, user: user, organisation: organisation)
    end
  end
  let(:upload) { fixture_file_upload('spec/fixtures/files/test_file.txt', 'text/plain') }

  before { ActsAsTenant.current_tenant = organisation }

  it 'creates the document and schedules processing' do
    allow(PostDocumentProcessingJob).to receive(:perform_later)

    outcome = described_class.call(post: post, file: upload)

    expect(outcome).to be_success
    expect(outcome.document.post).to eq(post)
    expect(PostDocumentProcessingJob).to have_received(:perform_later).once
  end

  it 'refuses a missing file' do
    expect(described_class.call(post: post, file: nil).code).to eq(:file_required)
  end

  it 'refuses a file above the ceiling' do
    stub_const('DirectUploadsGuard::MAX_BYTE_SIZE', 1)

    expect(described_class.call(post: post, file: upload).code).to eq(:file_too_large)
  end

  it 'refuses a content type the demo does not allow' do
    allow(Lalabase::Demo).to receive(:enabled?).and_return(true)

    expect(described_class.call(post: post, file: upload).code).to eq(:file_type_not_allowed)
  end
end
