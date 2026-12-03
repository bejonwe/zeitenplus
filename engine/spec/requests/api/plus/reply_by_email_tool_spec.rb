# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'MCP+ reply_by_email', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user, number: 11)
    end
  end
  let(:webhook_url) { 'https://n8n.example.test/webhook/reply' }

  before { grant_ticket_access(user: user, project: project) }

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def tool_names(auth_token)
    post '/api/plus/mcp', params: rpc('tools/list'), headers: plus_auth_headers(auth_token).merge('Content-Type' => 'application/json')
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(arguments, auth_token = token)
    post '/api/plus/mcp',
         params: rpc('tools/call', { name: 'reply_by_email', arguments: arguments }),
         headers: plus_auth_headers(auth_token).merge('Content-Type' => 'application/json')
    json_body
  end

  it 'is hidden from a read-only token and offered to a write token' do
    read_only = create_plus_token(user: user, organisation: organisation)

    expect(tool_names(read_only)).not_to include('reply_by_email')
    expect(tool_names(token)).to include('reply_by_email')
  end

  it 'writes the comment and enqueues the webhook for a ticket id' do
    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => webhook_url, 'PLUS_WEBHOOK_SECRET' => 'secret') do
      with_test_queue_adapter do
        response = call_tool({ project_id: project.id, ticket_id: ticket.id, body: 'Hello by mail' })
        expect(response.dig('result', 'isError')).to be_falsey
        payload = JSON.parse(response.dig('result', 'content', 0, 'text'))
        expect(payload['ticket_number']).to eq(11)
        expect(enqueued_jobs.map { |job| job[:job] }).to include(LalabasePlus::EmailWebhookJob)
      end
    end
  end

  it 'accepts a ticket number instead of a ticket id' do
    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => webhook_url, 'PLUS_WEBHOOK_SECRET' => 'secret') do
      with_test_queue_adapter do
        response = call_tool({ project_id: project.id, number: "##{ticket.number}", body: 'Hello by mail' })

        expect(response.dig('result', 'isError')).to be_falsey
        expect(JSON.parse(response.dig('result', 'content', 0, 'text'))['ticket_number']).to eq(11)
      end
    end
  end

  it 'answers a ticket of another project like a missing one' do
    other_project = create_plus_project(organisation)
    other_ticket = ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: other_project, organisation: organisation, creator: user)
    end

    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => webhook_url, 'PLUS_WEBHOOK_SECRET' => 'secret') do
      response = call_tool({ project_id: project.id, ticket_id: other_ticket.id, body: 'Hello' })

      expect(response.dig('result', 'content', 0, 'text')).to include('No ticket found')
    end
  end

  it 'refuses without a configured webhook' do
    with_env('PLUS_N8N_EMAIL_WEBHOOK_URL' => nil, 'PLUS_WEBHOOK_SECRET' => nil) do
      response = call_tool({ project_id: project.id, ticket_id: ticket.id, body: 'Hello' })

      expect(response.dig('result', 'isError')).to be(true)
      expect(response.dig('result', 'content', 0, 'text')).to include('webhook is not configured')
    end
  end
end
