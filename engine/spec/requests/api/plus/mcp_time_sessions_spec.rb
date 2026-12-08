# frozen_string_literal: true

require_relative '../../../engine_helper'

# R6 §5 over MCP+: list_time_sessions, update_time_session and delete_time_session.
# They share the REST rule objects (Listing, Amendment), so these specs pin the
# tool surface: schemas/visibility, the record authorization, the billed and
# confirmation guards, and the read-only refusal.
RSpec.describe 'MCP+ time sessions', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:foreign_user) { create_plus_actor(organisation: other_organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:other_project) { create_plus_project(organisation: organisation) }
  let(:foreign_project) { create_plus_project(organisation: other_organisation) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }
  let(:colleague_token) { create_plus_token(user: colleague, organisation: organisation, read_only: false) }

  let!(:permission) do
    create_plus_time_permission(user: user, project: project, can_view_all: true,
                                can_edit_all: true, can_delete_all: true)
  end

  let!(:own) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-11-05'),
                             duration: 60, description: 'own November')
  end
  let!(:billed) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-11-20'),
                             duration: 120, billed: true, description: 'already billed')
  end
  let!(:december) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-12-02'),
                             duration: 45, description: 'own December')
  end
  let!(:foreign) do
    create_plus_time_session(project: foreign_project, creator: foreign_user,
                             occurred_on: Time.zone.parse('2026-11-08'), duration: 90,
                             description: 'another organisation')
  end

  before do
    create_plus_time_permission(user: colleague, project: project, can_view_all: true,
                                can_edit_own: true, can_edit_all: false,
                                can_delete_own: true, can_delete_all: false)
  end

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

  describe 'the tool surface' do
    it 'appends the three time tools for a writing token' do
      expect(tool_names).to include('list_time_sessions', 'update_time_session', 'delete_time_session')
    end

    it 'hides the two writes from a read-only token but keeps the list' do
      names = tool_names(read_token)

      expect(names).to include('list_time_sessions')
      expect(names).not_to include('update_time_session', 'delete_time_session')
    end

    it 'refuses a mutating call from a read-only token at the MCP seam' do
      answer = Mcp::ToolCall.new(token: read_token, tool_class: Zeitenplus::Tools::UpdateTimeSession,
                                 args: { time_session_id: own.id, duration_minutes: 30 }).response
      result = JSON.parse(answer.to_h.to_json)

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('read_only')
      expect(own.reload.duration).to eq(60)
    end
  end

  describe 'list_time_sessions' do
    it 'lists the visible rows with the meta total of the filtered set' do
      result = call_tool('list_time_sessions',
                         { from: '2026-11-01', to: '2026-11-30', project_id: project.id, billed: 'false' })

      expect(result['isError']).to be_falsey
      body = payload(result)
      expect(body['data'].map { |row| row['id'] }).to contain_exactly(own.id)
      expect(body.dig('meta', 'total_minutes')).to eq(60)
      expect(body.dig('meta', 'per_page')).to eq(25)
    end

    it 'works for a read-only token' do
      result = call_tool('list_time_sessions', { creator: 'me' }, token: read_token)

      expect(result['isError']).to be_falsey
      expect(payload(result)['data'].map { |row| row['id'] }).to include(own.id)
    end

    it 'refuses an unusable filter as invalid_input' do
      result = call_tool('list_time_sessions', { billed: 'maybe' })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('invalid_input')
    end

    it 'serializes tags, start_time and end_time with the plus serializer' do
      ActsAsTenant.with_tenant(organisation) do
        Zeitenplus::TimeSessionSpan.create!(time_session_id: own.id, start_time: '09:00', end_time: '10:00')
        own.tag_list = ['KST ACME', 'beta']
      end

      result = call_tool('list_time_sessions', { project_id: project.id })

      expect(result['isError']).to be_falsey
      rows = payload(result)['data'].index_by { |row| row['id'] }
      expect(rows[own.id]).to include(
        'tags' => ['beta', 'kst acme'], 'start_time' => '09:00', 'end_time' => '10:00'
      )
      expect(rows[december.id]).to include('tags' => [], 'start_time' => nil, 'end_time' => nil)
    end

    it 'matches the REST GET /api/plus/v1/time_sessions payload for the same filters' do
      ActsAsTenant.with_tenant(organisation) do
        Zeitenplus::TimeSessionSpan.create!(time_session_id: own.id, start_time: '09:00', end_time: '10:00')
        own.tag_list = ['KST ACME']
      end

      filters = { from: '2026-11-01', to: '2026-12-31', project_id: project.id }
      get '/api/plus/v1/time_sessions', params: filters, headers: plus_auth_headers(write_token)
      rest_body = json_body

      result = call_tool('list_time_sessions', filters)
      expect(payload(result)).to eq(rest_body)
    end
  end

  describe 'update_time_session' do
    it 'updates the entry and answers the row' do
      result = call_tool('update_time_session',
                         { time_session_id: own.id, duration_minutes: 90, description: 'corrected' })

      expect(result['isError']).to be_falsey
      expect(payload(result)).to include(
        'id' => own.id, 'duration_minutes' => 90, 'description' => 'corrected'
      )
      expect(own.reload.duration).to eq(90)
    end

    it 'refuses a billed entry with billed and writes nothing' do
      result = call_tool('update_time_session', { time_session_id: billed.id, duration_minutes: 30 })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('billed')
      expect(billed.reload.duration).to eq(120)
    end

    it 'refuses a ticket of another project with use_move_or_rebook' do
      elsewhere = create_plus_ticket(project: other_project, creator: user)

      result = call_tool('update_time_session', { time_session_id: own.id, ticket_id: elsewhere.id })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('use_move_or_rebook')
      expect(own.reload.ticket_id).to be_nil
    end

    it 'refuses somebody else\'s entry without the edit-all right' do
      result = call_tool('update_time_session', { time_session_id: own.id, duration_minutes: 10 },
                         token: colleague_token)

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('forbidden')
      expect(own.reload.duration).to eq(60)
    end

    it 'answers an entry of another organisation as not found, touching nothing' do
      result = call_tool('update_time_session', { time_session_id: foreign.id, duration_minutes: 10 })

      expect(result['isError']).to be_falsey
      expect(result.dig('_meta', 'lalabase/kind')).to eq('empty')
      expect(foreign.reload.duration).to eq(90)
    end
  end

  describe 'delete_time_session' do
    it 'requires confirm: true and touches nothing without it' do
      result = call_tool('delete_time_session', { time_session_id: own.id })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('confirmation_required')
      expect(own.reload.deleted_at).to be_nil
    end

    it 'soft-deletes with confirm: true' do
      result = call_tool('delete_time_session', { time_session_id: own.id, confirm: true })

      expect(result['isError']).to be_falsey
      expect(payload(result)).to include('id' => own.id, 'deleted' => true)
      expect(TimeSession.unscoped.find(own.id).deleted_at).to be_present
    end

    it 'refuses a billed entry with billed' do
      result = call_tool('delete_time_session', { time_session_id: billed.id, confirm: true })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/reason')).to eq('billed')
      expect(billed.reload.deleted_at).to be_nil
    end

    it 'refuses somebody else\'s entry without the delete-all right' do
      result = call_tool('delete_time_session', { time_session_id: own.id, confirm: true },
                         token: colleague_token)

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('forbidden')
      expect(own.reload.deleted_at).to be_nil
    end

    it 'answers an entry of another organisation as not found' do
      result = call_tool('delete_time_session', { time_session_id: foreign.id, confirm: true })

      expect(result['isError']).to be_falsey
      expect(result.dig('_meta', 'lalabase/kind')).to eq('empty')
      expect(foreign.reload.deleted_at).to be_nil
    end
  end
end
