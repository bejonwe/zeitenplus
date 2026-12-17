# frozen_string_literal: true

require_relative '../../../engine_helper'

# POST /api/plus/v1/time_sessions/bill. The rule is unit-specified
# (Zeitenplus::TimeSessions::Billing); this proves the endpoint wires it: the
# admin-write gate, the answer (the same body as MCP+ bill_time_sessions), the
# refusal shapes and the Idempotency-Key replay.
RSpec.describe 'Plus API time session billing', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:admin) { create_plus_admin(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:token) { create_plus_token(user: admin, organisation: organisation, read_only: false) }

  let!(:first) { create_plus_time_session(project: project, creator: colleague, duration: 60) }
  let!(:second) { create_plus_time_session(project: project, creator: colleague, duration: 30) }

  after { ActsAsTenant.current_tenant = nil }

  def bill(with: token, key: nil, **body)
    request_headers = plus_auth_headers(with).merge('Content-Type' => 'application/json')
    request_headers['Idempotency-Key'] = key if key
    post '/api/plus/v1/time_sessions/bill', params: body, headers: request_headers, as: :json
  end

  def in_org(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def group_count
    in_org { TimeSessionGroup.count }
  end

  describe 'the admin-write gate' do
    it 'refuses a write token without the admin grant with admin_required' do
      bill(invoice_number: 'RE-1', time_session_ids: [first.id])

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('admin_required')
      expect(group_count).to eq(0)
    end

    it 'refuses a read-only token even when a grant row exists' do
      read_only = create_plus_token(user: admin, organisation: organisation, read_only: true)
      Zeitenplus::TokenPermission.create!(personal_access_token: read_only, admin_writes: true)

      bill(with: read_only, invoice_number: 'RE-1', time_session_ids: [first.id])

      expect(response).to have_http_status(:forbidden)
      expect(group_count).to eq(0)
    end
  end

  context 'with the admin grant' do
    before { Zeitenplus::Permissions.grant_admin!(token) }

    it 'creates and bills the Abrechnung and answers the billing with the rows' do
      bill(invoice_number: 'RE-2026-1578', time_session_ids: [first.id, second.id], billed_on: '2026-12-15')

      expect(response).to have_http_status(:ok)
      group = in_org { TimeSessionGroup.find_by!(invoice_number: 'RE-2026-1578') }
      expect(json_body.keys).to eq(%w[action dry_run billing other_session_ids time_sessions])
      expect(json_body).to include('action' => 'created_and_billed', 'dry_run' => false, 'other_session_ids' => [])
      expect(json_body['billing']).to eq(
        'id' => group.id, 'name' => 'RE-2026-1578', 'invoice_number' => 'RE-2026-1578', 'billed' => true,
        'billed_at' => '2026-12-15', 'time_session_count' => 2, 'total_minutes' => 90
      )
      expect(json_body['time_sessions']).to all(include('billed' => true, 'invoice_number' => 'RE-2026-1578',
                                                        'billing_id' => group.id))
    end

    it 'answers the same body as the MCP+ tool' do
      bill(invoice_number: 'RE-DRY', time_session_ids: [first.id], dry_run: true)
      rest_body = json_body

      post '/api/plus/mcp',
           params: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                     params: { name: 'bill_time_sessions',
                               arguments: { invoice_number: 'RE-DRY', time_session_ids: [first.id],
                                            dry_run: true } } }.to_json,
           headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')

      expect(JSON.parse(json_body.dig('result', 'content', 0, 'text'))).to eq(rest_body)
      expect(rest_body['action']).to eq('would_create_and_bill')
      expect(group_count).to eq(0)
    end

    it 'assigns to an existing unbilled Abrechnung and reports its other entries' do
      group = in_org { create(:time_session_group, organisation: organisation, creator: admin, invoice_number: 'RE-2') }
      in_org { TimeSession.where(id: second.id).update_all(time_session_group_id: group.id) }

      bill(invoice_number: 'RE-2', time_session_ids: [first.id])

      expect(response).to have_http_status(:ok)
      expect(json_body).to include('action' => 'assigned_and_billed', 'other_session_ids' => [second.id])
      expect(json_body.dig('billing', 'time_session_count')).to eq(2)
    end

    it 'refuses invalid input with 422, a code and a reason, without echoing the value' do
      bill(invoice_number: 'RE 1', time_session_ids: [first.id])

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body).to include('error' => 'invalid_invoice_number', 'code' => 'refused',
                                   'reason' => 'invalid_invoice_number')
      expect(json_body['message']).to be_present
      expect(response.body).not_to include('RE 1')
    end

    it 'refuses invoice_already_billed with 422' do
      bill(invoice_number: 'RE-1', time_session_ids: [first.id])

      bill(invoice_number: 'RE-1', time_session_ids: [first.id, second.id])

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body).to include('code' => 'refused', 'reason' => 'invoice_already_billed')
    end

    it 'refuses entries billed under another invoice with 422 sessions_billed' do
      bill(invoice_number: 'RE-1', time_session_ids: [first.id])

      bill(invoice_number: 'RE-2', time_session_ids: [first.id, second.id])

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body).to include('code' => 'refused', 'reason' => 'sessions_billed')
      expect(group_count).to eq(1)
    end

    it 'answers entries outside the reach with 404 sessions_not_found and a count only' do
      unknown = SecureRandom.uuid

      bill(invoice_number: 'RE-1', time_session_ids: [first.id, unknown])

      expect(response).to have_http_status(:not_found)
      expect(json_body).to include('error' => 'sessions_not_found', 'code' => 'not_found',
                                   'reason' => 'sessions_not_found')
      expect(response.body).not_to include(unknown)
      expect(group_count).to eq(0)
    end

    it 'answers a member without the billing right with 403 forbidden' do
      create_plus_time_permission(user: colleague, project: project)
      member_token = create_plus_token(user: colleague, organisation: organisation, read_only: false)
      Zeitenplus::Permissions.grant_admin!(member_token)

      bill(with: member_token, invoice_number: 'RE-1', time_session_ids: [first.id])

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('forbidden')
      expect(group_count).to eq(0)
    end

    it 'replays a repeated Idempotency-Key with the stored answer' do
      bill(invoice_number: 'RE-KEY', time_session_ids: [first.id], key: 'bill-rest-1')
      first_answer = json_body

      bill(invoice_number: 'RE-KEY', time_session_ids: [first.id], key: 'bill-rest-1')

      expect(response).to have_http_status(:ok)
      expect(json_body).to eq(first_answer)
      expect(json_body['action']).to eq('created_and_billed')
      expect(group_count).to eq(1)
    end
  end
end
