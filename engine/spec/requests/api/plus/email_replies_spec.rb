# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'POST /api/plus/v1/tickets/:ticket_id/email_replies', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, number: 7)
    end
  end
  let(:webhook_url) { 'https://n8n.example.test/webhook/lalabase-reply' }
  let(:secret) { 's3cret' }

  before { grant_ticket_access(user: user, project: project) }

  def reply(body: 'Thank you for your message.', customer_description: nil, with_token: token)
    payload = { body: body }
    payload[:customer_description] = customer_description if customer_description
    post("/api/plus/v1/tickets/#{ticket.id}/email_replies",
         params: payload.to_json,
         headers: plus_auth_headers(with_token).merge('Content-Type' => 'application/json'))
  end

  def post_count
    ActsAsTenant.with_tenant(organisation) { Post.count }
  end

  context 'with a configured webhook' do
    around do |example|
      with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => webhook_url, 'PLUS_WEBHOOK_SECRET' => secret) { example.run }
    end

    it 'writes the comment marked as sent by email and enqueues the webhook' do
      inbound_post = ActsAsTenant.with_tenant(organisation) do
        create(:post, ticket: ticket, user: user, organisation: organisation)
      end
      ActsAsTenant.with_tenant(organisation) do
        LalabasePlus::ExternalRef.create!(organisation: organisation, record: inbound_post,
                                          kind: 'email_message_id', value: '<customer-1@example.test>')
      end

      with_test_queue_adapter do
        expect { reply(customer_description: 'Re: your request') }
          .to change { post_count }.by(1)

        expect(response).to have_http_status(:created)
        comment_id = json_body.dig('data', 'id')
        body = json_body.dig('data', 'body_text')
        expect(body).to include(I18n.t('lalabase_plus.email_replies.sent_by_email', locale: :de))
        expect(body).to include('Re: your request')
        expect(body).to include('Thank you for your message.')

        job = enqueued_jobs.find { |entry| entry[:job] == LalabasePlus::EmailWebhookJob }
        expect(job).to be_present
        payload = job[:args].first
        expect(payload).to include(
          'event' => 'email_reply',
          'ticket_id' => ticket.id,
          'ticket_number' => 7,
          'project_id' => project.id,
          'project_name' => project.name,
          'comment_id' => comment_id,
          'sender_email' => user.email,
          'last_inbound_message_id' => '<customer-1@example.test>'
        )
      end
    end

    it 'runs the job with the signed delivery' do
      allow(LalabasePlus::Webhooks::SignedDelivery).to receive(:call)

      with_test_queue_adapter do
        reply
        perform_enqueued_jobs(only: LalabasePlus::EmailWebhookJob)
      end

      expect(LalabasePlus::Webhooks::SignedDelivery).to have_received(:call).with(
        url: webhook_url,
        payload: hash_including('event' => 'email_reply', 'ticket_id' => ticket.id),
        secret: secret
      )
    end

    it 'refuses an empty body' do
      reply(body: '')

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  context 'without a webhook configuration' do
    around do |example|
      with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => nil, 'PLUS_WEBHOOK_SECRET' => nil) { example.run }
    end

    it 'answers 503 and writes nothing' do
      expect { reply }.not_to(change { post_count })

      expect(response).to have_http_status(:service_unavailable)
      expect(json_body['code']).to eq('webhook_not_configured')
    end
  end

  it 'refuses a read-only token' do
    read_only = create_plus_token(user: user, organisation: organisation)
    reply(with_token: read_only)

    expect(response).to have_http_status(:forbidden)
    expect(json_body['code']).to eq('read_only')
  end
end
