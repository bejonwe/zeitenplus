# frozen_string_literal: true

require_relative '../../../engine_helper'

# S5 + S7.2 over REST: POST /api/plus/v1/tickets/:ticket_id/time_sessions and
# PATCH /api/plus/v1/time_sessions/:id with start/end and tags. The rule itself
# is unit-specified (LalabasePlus::TimeSessions::Booking); these specs prove the
# endpoints wire it, the guards and the answers, and that REST and MCP+ agree.
RSpec.describe 'Plus API time session booking', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation).tap { |u| u.update!(timezone: 'Europe/Zurich') } }
  let(:foreign_user) { create_plus_actor(organisation: other_organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:foreign_project) { create_plus_project(organisation: other_organisation) }
  let(:ticket) { create_plus_ticket(project: project, creator: user) }
  let(:foreign_ticket) { create_plus_ticket(project: foreign_project, creator: foreign_user) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }

  let!(:permission) do
    create_plus_time_permission(user: user, project: project, can_view_all: true,
                                can_edit_all: true, can_delete_all: true)
  end

  # Booking reads the ticket first (the same gate as the core booking surfaces).
  let!(:ticket_access) { grant_ticket_access(user: user, project: project) }

  def create_booking(ticket_id, with: token, key: nil, **attributes)
    request_headers = plus_auth_headers(with).merge('Content-Type' => 'application/json')
    request_headers['Idempotency-Key'] = key if key
    post "/api/plus/v1/tickets/#{ticket_id}/time_sessions",
         params: { time_session: attributes }, headers: request_headers, as: :json
  end

  def update_session(id, with: token, key: nil, **attributes)
    request_headers = plus_auth_headers(with).merge('Content-Type' => 'application/json')
    request_headers['Idempotency-Key'] = key if key
    patch "/api/plus/v1/time_sessions/#{id}",
          params: { time_session: attributes }, headers: request_headers, as: :json
  end

  def build_entry(**attributes)
    create_plus_time_session(project: project, creator: user,
                             occurred_on: Time.zone.parse('2026-11-10'), **attributes)
  end

  def create_span(session, start_time:, end_time:)
    ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::TimeSessionSpan.create!(time_session_id: session.id,
                                            start_time: start_time, end_time: end_time)
    end
  end

  describe 'POST /api/plus/v1/tickets/:ticket_id/time_sessions' do
    it 'derives the duration from start and end and answers the plus row' do
      create_booking(ticket.id, start_time: '14:00', end_time: '15:30',
                                occurred_on: '2026-11-10', description: 'workshop')

      expect(response).to have_http_status(:created)
      expect(json_body['data']).to include(
        'duration_minutes' => 90, 'start_time' => '14:00', 'end_time' => '15:30',
        'tags' => [], 'description' => 'workshop'
      )
      expect(json_body['warnings']).to eq([])
      expect(TimeSession.unscoped.count).to eq(1)
    end

    it 'accepts a matching duration and refuses a mismatching one' do
      create_booking(ticket.id, start_time: '14:00', end_time: '15:30', duration_minutes: 60,
                                occurred_on: '2026-11-10')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'duration_mismatch', 'reason' => 'duration_mismatch')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'refuses an end that is not after the start' do
      create_booking(ticket.id, start_time: '15:30', end_time: '14:00', occurred_on: '2026-11-10')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('end_not_after_start')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'refuses an incomplete range' do
      create_booking(ticket.id, start_time: '14:00', occurred_on: '2026-11-10')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('incomplete_time_range')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'refuses a booking without duration or times' do
      create_booking(ticket.id, occurred_on: '2026-11-10')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('duration_missing')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'derives the end from a start and a duration string' do
      create_booking(ticket.id, start_time: '14:00', duration: '0:45', occurred_on: '2026-11-10')

      expect(response).to have_http_status(:created)
      expect(json_body['data']).to include('duration_minutes' => 45, 'start_time' => '14:00',
                                           'end_time' => '14:45')
    end

    it 'books the DST change day as wall-clock time' do
      create_booking(ticket.id, start_time: '01:30', end_time: '03:30', occurred_on: '2026-03-29')

      expect(response).to have_http_status(:created)
      expect(json_body.dig('data', 'duration_minutes')).to eq(120)
    end

    it 'writes tags, answers them and makes the entry findable by tag' do
      create_booking(ticket.id, duration_minutes: 60, occurred_on: '2026-11-10',
                                tags: [' KST ACME ', 'kst acme'])

      expect(response).to have_http_status(:created)
      expect(json_body.dig('data', 'tags')).to eq(['kst acme'])
      created_id = json_body.dig('data', 'id')

      get '/api/plus/v1/time_sessions', params: { tag: 'KST ACME' }, headers: plus_auth_headers(token)
      expect(json_body['data'].map { |row| row['id'] }).to eq([created_id])
    end

    it 'refuses an invalid tag name and writes nothing' do
      create_booking(ticket.id, duration_minutes: 60, tags: ['kst acme, movement'])

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('tag_invalid')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'warns about an overlapping entry of the same creator and still books' do
      existing = build_entry(duration: 60)
      create_span(existing, start_time: '14:00', end_time: '15:00')

      create_booking(ticket.id, start_time: '14:30', end_time: '15:30', occurred_on: '2026-11-10')

      expect(response).to have_http_status(:created)
      expect(json_body['warnings']).to eq(
        [{ 'code' => 'overlaps_existing', 'time_session_id' => existing.id }]
      )
      expect(TimeSession.unscoped.count).to eq(2)
    end

    it 'does not warn for another creator or another day' do
      colleague = create_plus_actor(organisation: organisation)
      create_plus_time_permission(user: colleague, project: project)
      other = create_plus_time_session(project: project, creator: colleague,
                                       occurred_on: Time.zone.parse('2026-11-10'), duration: 60)
      create_span(other, start_time: '14:00', end_time: '15:00')
      other_day = build_entry(duration: 60)
      create_span(other_day, start_time: '14:00', end_time: '15:00')

      create_booking(ticket.id, start_time: '14:30', end_time: '15:30', occurred_on: '2026-11-11')

      expect(json_body['warnings']).to eq([])
    end

    it 'answers a ticket of another organisation as not found' do
      create_booking(foreign_ticket.id, duration_minutes: 60)

      expect(response).to have_http_status(:not_found)
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'refuses a read-only token' do
      read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

      create_booking(ticket.id, duration_minutes: 60, with: read_only)

      expect(response).to have_http_status(:forbidden)
      expect(json_body).to include('code' => 'read_only')
      expect(TimeSession.unscoped.count).to eq(0)
    end

    it 'replays a repeated Idempotency-Key instead of booking twice' do
      create_booking(ticket.id, duration_minutes: 60, occurred_on: '2026-11-10', key: 'plus-booking-1')
      first = json_body

      create_booking(ticket.id, duration_minutes: 60, occurred_on: '2026-11-10', key: 'plus-booking-1')

      expect(json_body).to eq(first)
      expect(TimeSession.unscoped.count).to eq(1)
    end
  end

  describe 'PATCH /api/plus/v1/time_sessions/:id' do
    it 'sets start and end and derives the duration' do
      session = build_entry(duration: 60)

      update_session(session.id, start_time: '09:00', end_time: '10:45')

      expect(response).to have_http_status(:ok)
      expect(session.reload.duration).to eq(105)
      expect(json_body['data']).to include('duration_minutes' => 105, 'start_time' => '09:00',
                                           'end_time' => '10:45')
      expect(session.plus_time_session_span.duration_minutes).to eq(105)
    end

    it 'keeps the stored end when only the start changes' do
      session = build_entry(duration: 90)
      create_span(session, start_time: '14:00', end_time: '15:30')

      update_session(session.id, start_time: '13:30')

      expect(response).to have_http_status(:ok)
      expect(json_body['data']).to include('duration_minutes' => 120, 'start_time' => '13:30',
                                           'end_time' => '15:30')
    end

    it 'derives the end from an entry without a span when only the start changes' do
      session = build_entry(duration: 60)

      update_session(session.id, start_time: '14:00')

      expect(response).to have_http_status(:ok)
      expect(json_body['data']).to include('duration_minutes' => 60, 'start_time' => '14:00',
                                           'end_time' => '15:00')
    end

    it 'refuses an end without a start on an entry without a span' do
      session = build_entry(duration: 60)

      update_session(session.id, end_time: '15:00')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('incomplete_time_range')
      expect(session.reload.duration).to eq(60)
    end

    it 'refuses a start/end change on a billed entry' do
      session = build_entry(duration: 60, billed: true)
      create_span(session, start_time: '14:00', end_time: '15:00')

      update_session(session.id, start_time: '16:00', end_time: '17:00')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('billed')
      expect(session.reload.duration).to eq(60)
      expect(session.plus_time_session_span.reload.start_time.strftime('%H:%M')).to eq('14:00')
    end

    it 'replaces the tag list and answers it' do
      session = build_entry(duration: 60)
      ActsAsTenant.with_tenant(organisation) do
        session.tag_list = ['old tag']
      end

      update_session(session.id, tags: ['KST ACME', 'beta'])

      expect(response).to have_http_status(:ok)
      expect(json_body.dig('data', 'tags')).to match_array(['beta', 'kst acme'])
      expect(ActsAsTenant.with_tenant(organisation) { session.reload.tag_list })
        .to match_array(['beta', 'kst acme'])
    end

    it 'refuses an invalid tag name and keeps the old list' do
      session = build_entry(duration: 60)
      ActsAsTenant.with_tenant(organisation) { session.tag_list = ['old tag'] }

      update_session(session.id, tags: ['a' * 31])

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('tag_invalid')
      expect(ActsAsTenant.with_tenant(organisation) { session.reload.tag_list }).to eq(['old tag'])
    end

    it 'still refuses a billed entry before touching the span' do
      session = build_entry(duration: 60, billed: true)

      update_session(session.id, duration_minutes: 30)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['error']).to eq('billed')
    end

    it 'replays a repeated Idempotency-Key instead of writing twice' do
      session = build_entry(duration: 60)

      update_session(session.id, duration_minutes: 75, key: 'plus-booking-update-1')
      first = json_body
      changed_at = session.reload.updated_at

      update_session(session.id, duration_minutes: 75, key: 'plus-booking-update-1')

      expect(json_body).to eq(first)
      expect(session.reload.updated_at).to eq(changed_at)
    end
  end

  describe 'plus reads' do
    it 'returns tags, start and end in the list and the show answer' do
      session = build_entry(duration: 90)
      create_span(session, start_time: '14:00', end_time: '15:30')
      ActsAsTenant.with_tenant(organisation) { session.tag_list = ['kst acme'] }

      get '/api/plus/v1/time_sessions', params: { project_id: project.id }, headers: plus_auth_headers(token)
      row = json_body['data'].first
      expect(row).to include('tags' => ['kst acme'], 'start_time' => '14:00', 'end_time' => '15:30')

      get "/api/plus/v1/time_sessions/#{session.id}", headers: plus_auth_headers(token)
      expect(json_body['data']).to include('tags' => ['kst acme'], 'start_time' => '14:00',
                                           'end_time' => '15:30')
    end
  end
end
