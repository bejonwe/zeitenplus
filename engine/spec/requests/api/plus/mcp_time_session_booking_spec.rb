# frozen_string_literal: true

require_relative '../../../engine_helper'

# S5 + S7.2 over MCP+: create_time_session_plus and the extended
# update_time_session. They share LalabasePlus::TimeSessions::Booking with REST,
# so these specs pin the tool surface and the parity of the answer.
RSpec.describe 'MCP+ time session booking', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:foreign_user) { create_plus_actor(organisation: other_organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:foreign_project) { create_plus_project(organisation: other_organisation) }
  let(:ticket) { create_plus_ticket(project: project, creator: user) }
  let(:foreign_ticket) { create_plus_ticket(project: foreign_project, creator: foreign_user) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }

  let!(:permission) do
    create_plus_time_permission(user: user, project: project, can_view_all: true,
                                can_edit_all: true, can_delete_all: true)
  end

  let!(:ticket_access) { grant_ticket_access(user: user, project: project) }

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def tool_names(token = write_token)
    post '/api/plus/mcp', params: rpc('tools/list'),
                          headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(name, arguments, token: write_token)
    post '/api/plus/mcp',
         params: rpc('tools/call', { name: name, arguments: arguments }),
         headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')
    json_body.fetch('result')
  end

  def payload(result)
    JSON.parse(result['content'].first['text'])
  end

  def build_entry(**attributes)
    create_plus_time_session(project: project, creator: user,
                             occurred_on: Time.zone.parse('2026-11-10'), **attributes)
  end

  describe 'the tool surface' do
    it 'appends create_time_session_plus for a writing token' do
      expect(tool_names).to include('create_time_session_plus')
    end

    it 'hides the mutating create from a read-only token' do
      expect(tool_names(read_token)).not_to include('create_time_session_plus')
    end

    it 'refuses a create from a read-only token at the MCP seam' do
      answer = Mcp::ToolCall.new(token: read_token, tool_class: LalabasePlus::Tools::CreateTimeSessionPlus,
                                 args: { ticket_id: ticket.id, duration_minutes: 60 }).response
      result = JSON.parse(answer.to_h.to_json)

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('read_only')
      expect(TimeSession.unscoped.count).to eq(0)
    end
  end

  describe 'create_time_session_plus' do
    it 'books from start and end, writes tags and answers the plus row' do
      result = call_tool('create_time_session_plus',
                         { ticket_id: ticket.id, start_time: '14:00', end_time: '15:30',
                           occurred_on: '2026-11-10', tags: ['KST ACME'] })

      expect(result['isError']).to be_falsey
      expect(payload(result)).to include('duration_minutes' => 90, 'start_time' => '14:00',
                                         'end_time' => '15:30', 'tags' => ['kst acme'],
                                         'warnings' => [])
    end

    it 'refuses a duration that does not match the span' do
      result = call_tool('create_time_session_plus',
                         { ticket_id: ticket.id, start_time: '14:00', end_time: '15:30',
                           duration_minutes: 60 })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('duration_mismatch')
      expect(result.dig('_meta', 'lalabase/code')).to eq('refused')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'refuses an invalid tag list before writing' do
      result = call_tool('create_time_session_plus',
                         { ticket_id: ticket.id, duration_minutes: 60, tags: ['a' * 31] })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('tag_invalid')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'answers a ticket of another organisation as empty' do
      result = call_tool('create_time_session_plus',
                         { ticket_id: foreign_ticket.id, duration_minutes: 60 })

      expect(result['isError']).to be_falsey
      expect(result.dig('_meta', 'lalabase/kind')).to eq('empty')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'warns about an overlapping entry and still books' do
      existing = build_entry(duration: 60)
      ActsAsTenant.with_tenant(organisation) do
        LalabasePlus::TimeSessionSpan.create!(time_session_id: existing.id,
                                              start_time: '14:00', end_time: '15:00')
      end

      result = call_tool('create_time_session_plus',
                         { ticket_id: ticket.id, start_time: '14:30', end_time: '15:30',
                           occurred_on: '2026-11-10' })

      expect(result['isError']).to be_falsey
      expect(payload(result)['warnings']).to eq(
        [{ 'code' => 'overlaps_existing', 'time_session_id' => existing.id }]
      )
    end
  end

  describe 'update_time_session' do
    it 'sets start/end and replaces the tags' do
      session = build_entry(duration: 60)

      result = call_tool('update_time_session',
                         { time_session_id: session.id, start_time: '09:00', end_time: '10:30',
                           tags: ['beta'] })

      expect(result['isError']).to be_falsey
      expect(payload(result)).to include('duration_minutes' => 90, 'start_time' => '09:00',
                                         'end_time' => '10:30', 'tags' => ['beta'])
      expect(session.reload.duration).to eq(90)
    end
  end

  describe 'parity with REST' do
    it 'books the same duration, span and tags through both surfaces' do
      post "/api/plus/v1/tickets/#{ticket.id}/time_sessions",
           params: { time_session: { start_time: '14:00', end_time: '15:30',
                                     occurred_on: '2026-11-10', tags: ['KST ACME'] } },
           headers: plus_auth_headers(write_token).merge('Content-Type' => 'application/json'),
           as: :json
      rest = json_body['data']

      result = call_tool('create_time_session_plus',
                         { ticket_id: ticket.id, start_time: '14:00', end_time: '15:30',
                           occurred_on: '2026-11-11', tags: ['KST ACME'] })
      mcp = payload(result)

      %w[duration_minutes start_time end_time tags].each do |key|
        expect(mcp[key]).to eq(rest[key])
      end
    end
  end
end
