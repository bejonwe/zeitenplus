# frozen_string_literal: true

require_relative '../../../engine_helper'

# MCP+ bill_time_sessions. The rule is unit-specified
# (Zeitenplus::TimeSessions::Billing); this proves the tool wires it: who sees
# the tool, the answer shape, coded refusals and the idempotency-key replay.
RSpec.describe 'MCP+ bill_time_sessions', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:admin) { create_plus_admin(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:write_token) { create_plus_token(user: admin, organisation: organisation, read_only: false) }
  let(:read_only_token) { create_plus_token(user: admin, organisation: organisation, read_only: true) }

  let!(:first) { create_plus_time_session(project: project, creator: colleague, duration: 60) }
  let!(:second) { create_plus_time_session(project: project, creator: colleague, duration: 30) }

  after { ActsAsTenant.current_tenant = nil }

  def rpc(method, params, token: write_token)
    post '/api/plus/mcp',
         params: { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json,
         headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')
    json_body
  end

  def tool_names(token: write_token)
    rpc('tools/list', {}, token: token).dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(arguments, token: write_token)
    rpc('tools/call', { name: 'bill_time_sessions', arguments: arguments }, token: token)['result']
  end

  def payload(result)
    expect(result['isError']).to be_falsey, "expected a successful tool answer, got #{result.inspect}"
    JSON.parse(result.dig('content', 0, 'text'))
  end

  def in_org(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def group_count
    in_org { TimeSessionGroup.count }
  end

  it 'is the last MCP+ tool in the registry' do
    expect(Zeitenplus::Tools::Registry::MCP.last).to eq(Zeitenplus::Tools::BillTimeSessions)
  end

  describe 'tools/list' do
    it 'is hidden from a write token without the admin grant and listed with it' do
      expect(tool_names).not_to include('bill_time_sessions')

      Zeitenplus::Permissions.grant_admin!(write_token)

      expect(tool_names).to include('bill_time_sessions')
    end

    it 'is hidden from a read-only token even with a grant row' do
      Zeitenplus::TokenPermission.create!(personal_access_token: read_only_token, admin_writes: true)

      expect(tool_names(token: read_only_token)).not_to include('bill_time_sessions')
    end

    it 'describes its input with the two required keys and an idempotency key' do
      Zeitenplus::Permissions.grant_admin!(write_token)
      tool = rpc('tools/list', {}).dig('result', 'tools').find { |entry| entry['name'] == 'bill_time_sessions' }

      expect(tool.dig('inputSchema', 'required')).to eq(%w[invoice_number time_session_ids])
      expect(tool.dig('inputSchema', 'properties').keys).to include(
        'invoice_number', 'time_session_ids', 'name', 'billed_on', 'dry_run', 'move_from_other_groups',
        'idempotency_key'
      )
    end
  end

  describe 'without the admin grant' do
    it 'is not callable over MCP' do
      result = call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id] })

      expect(result).to be_nil
      expect(json_body.dig('error', 'message')).to be_present
      expect(group_count).to eq(0)
    end

    it 'refuses a direct call in the tool body too' do
      context = ::Lalabase::Tools::Context.new(actor: admin, reach: write_token.reach, token: write_token)

      result = Zeitenplus::Tools::BillTimeSessions.execute(
        args: { invoice_number: 'RE-1', time_session_ids: [first.id] }, context: context
      )

      expect(result.success?).to be(false)
      expect(result.error_code).to eq(:forbidden)
      expect(group_count).to eq(0)
    end
  end

  context 'with the admin grant' do
    before { Zeitenplus::Permissions.grant_admin!(write_token) }

    it 'creates and bills the Abrechnung and answers the billing with the rows' do
      body = payload(call_tool({ invoice_number: 'RE-2026-1578', time_session_ids: [first.id, second.id],
                                 billed_on: '2026-12-15' }))

      group = in_org { TimeSessionGroup.find_by!(invoice_number: 'RE-2026-1578') }
      expect(body.keys).to eq(%w[action dry_run billing other_session_ids time_sessions])
      expect(body).to include('action' => 'created_and_billed', 'dry_run' => false, 'other_session_ids' => [])
      expect(body['billing']).to eq(
        'id' => group.id, 'name' => 'RE-2026-1578', 'invoice_number' => 'RE-2026-1578', 'billed' => true,
        'billed_at' => '2026-12-15', 'time_session_count' => 2, 'total_minutes' => 90
      )
      expect(body['time_sessions'].map { |row| row['id'] }).to eq([first.id, second.id])
      expect(body['time_sessions']).to all(include('billed' => true, 'invoice_number' => 'RE-2026-1578',
                                                   'billing_id' => group.id))
    end

    it 'answers a dry run without writing' do
      body = payload(call_tool({ invoice_number: 'RE-DRY', time_session_ids: [first.id], dry_run: true }))

      expect(body).to include('action' => 'would_create_and_bill', 'dry_run' => true)
      expect(body.dig('billing', 'id')).to be_nil
      expect(body['time_sessions'].first).to include('billed' => false, 'billing_id' => nil)
      expect(group_count).to eq(0)
    end

    it 'answers already_billed on a re-run without writing again' do
      call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id, second.id] })

      body = payload(call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id, second.id] }))

      expect(body['action']).to eq('already_billed')
      expect(group_count).to eq(1)
    end

    it 'replays a repeated idempotency key with the stored answer' do
      arguments = { invoice_number: 'RE-KEY', time_session_ids: [first.id], idempotency_key: 'bill-mcp-1' }

      first_answer = call_tool(arguments)
      second_answer = call_tool(arguments)

      expect(second_answer['content']).to eq(first_answer['content'])
      expect(payload(second_answer)['action']).to eq('created_and_billed')
      expect(group_count).to eq(1)
    end

    it 'refuses unknown arguments instead of silently dropping them (e.g. dryRun typo)' do
      result = call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id], dryRun: true })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('invalid_input')
      expect(result.dig('content', 0, 'text')).to include('dryRun')
      expect(group_count).to eq(0)
      expect(in_org { first.reload.billed? }).to be(false)
    end

    it 'refuses with a code and a reason, without echoing the caller value' do
      result = call_tool({ invoice_number: 'RE 1', time_session_ids: [first.id] })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('refused')
      expect(result.dig('_meta', 'lalabase/reason')).to eq('invalid_invoice_number')
      expect(result.dig('content', 0, 'text')).not_to include('RE 1')
    end

    it 'refuses invoice_already_billed for a billed invoice without all entries' do
      call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id] })

      result = call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id, second.id] })

      expect(result.dig('_meta', 'lalabase/reason')).to eq('invoice_already_billed')
    end

    it 'answers entries outside the reach as not found with a count only' do
      unknown = SecureRandom.uuid

      result = call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id, unknown] })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('not_found')
      expect(result.dig('_meta', 'lalabase/reason')).to eq('sessions_not_found')
      expect(result.dig('content', 0, 'text')).not_to include(unknown)
      expect(group_count).to eq(0)
    end

    it 'answers a member without the billing right as not authorized' do
      create_plus_time_permission(user: colleague, project: project)
      member_token = create_plus_token(user: colleague, organisation: organisation, read_only: false)
      Zeitenplus::Permissions.grant_admin!(member_token)

      result = call_tool({ invoice_number: 'RE-1', time_session_ids: [first.id] }, token: member_token)

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('forbidden')
      expect(group_count).to eq(0)
    end
  end
end
