# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::Tickets::EmailReply do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create(:user) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, number: 3)
    end
  end
  let(:secret) { 'unit-secret' }
  let(:url) { 'https://n8n.example.test/hook' }

  before { ActsAsTenant.current_tenant = organisation }

  around do |example|
    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => url, 'PLUS_WEBHOOK_SECRET' => secret) { example.run }
  end

  def build_reply(body: 'Hello', customer_description: nil)
    described_class.new(ticket: ticket, current_user: user, body: body,
                        customer_description: customer_description)
  end

  it 'refuses without a webhook configuration' do
    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => nil) do
      expect(build_reply.refusal).to eq(:webhook_not_configured)
    end
  end

  it 'refuses an empty body' do
    expect(build_reply(body: '  ').refusal).to eq(:body_empty)
  end

  it 'stores the marker, the customer description and the body' do
    reply = build_reply(body: 'Message', customer_description: 'Re: request')
    post = reply.build_post

    outcome = nil
    with_test_queue_adapter { outcome = reply.save }

    expect(outcome).to be_success
    text = post.plain_text_version
    expect(text).to include(I18n.t('lalabase_plus.email_replies.sent_by_email', locale: :de))
    expect(text).to include('Re: request')
    expect(text).to include('Message')
  end

  it 'builds the payload from the ticket, creator and latest inbound ref' do
    inbound = create(:post, ticket: ticket, user: user, organisation: organisation)
    LalabasePlus::ExternalRef.create!(organisation: organisation, record: inbound,
                                      kind: 'email_message_id', value: '<last@example.test>')
    reply = build_reply
    post = reply.build_post

    outcome = nil
    with_test_queue_adapter { outcome = reply.save }

    expect(outcome.payload).to include(
      'ticket_id' => ticket.id, 'ticket_number' => 3, 'comment_id' => post.id,
      'sender_email' => user.email, 'last_inbound_message_id' => '<last@example.test>'
    )
  end
end
