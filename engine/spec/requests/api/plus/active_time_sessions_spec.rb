# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'Plus active time sessions', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, timezone: 'Europe/Berlin', language_preference: 'de') }
  let(:other_user) { create(:user, timezone: 'Europe/Berlin') }
  let(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, name: 'Apollo') }
  end
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, organisation: organisation, project: project, creator: user, title: 'Fix layout')
    end
  end
  let(:meeting) do
    ActsAsTenant.with_tenant(organisation) do
      create(:meeting, organisation: organisation, project: project, creator: user, title: 'Daily Sync')
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation,
                          role: create(:admin_role, organisation: organisation), active: true)
      create(:membership, user: other_user, organisation: organisation,
                          role: create(:role, organisation: organisation), active: true)
    end
    ActsAsTenant.current_tenant = organisation
    sign_in user
  end

  after { ActsAsTenant.current_tenant = nil }

  describe 'authentication' do
    it 'requires a signed-in browser session' do
      sign_out user
      get '/api/plus/time_sessions/active', params: { organisation_id: organisation.id }
      expect(response).to have_http_status(:redirect)
    end
  end

  describe 'GET /api/plus/time_sessions/active' do
    it 'lists only the signed-in user active sessions in the organisation with timezone and bookable projects' do
      mine = Zeitenplus::ActiveTimeSession.create!(
        organisation: organisation, user: user, project: project, ticket: ticket,
        occurred_on: Date.new(2026, 12, 8), start_time: '09:15', description: 'My work'
      )
      Zeitenplus::ActiveTimeSession.create!(
        organisation: organisation, user: other_user, project: project, ticket: ticket,
        occurred_on: Date.new(2026, 12, 8), start_time: '10:00'
      )

      get '/api/plus/time_sessions/active', params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['time_zone']).to eq('Europe/Berlin')
      expect(body['bookable_project_ids']).to include(project.id)
      expect(body['active_time_sessions'].map { |s| s['id'] }).to eq([mine.id])
      expect(body['active_time_sessions'].first).to include(
        'ticket_id' => ticket.id,
        'ticket_title' => 'Fix layout',
        'start_time' => '09:15',
        'description' => 'My work'
      )
    end

    it 'omits ticket title and url when the member lacks tickets read access' do
      member = create_plus_actor(organisation: organisation, admin: false)
      create_plus_time_permission(user: member, project: project, can_create_own: true, can_view_own: true)
      Zeitenplus::ActiveTimeSession.create!(
        organisation: organisation, user: member, project: project, ticket: ticket,
        occurred_on: Date.new(2026, 12, 8), start_time: '09:15'
      )

      sign_in member
      get '/api/plus/time_sessions/active', params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:ok)
      entry = response.parsed_body['active_time_sessions'].first
      expect(entry['ticket_id']).to eq(ticket.id)
      expect(entry['ticket_title']).to be_nil
      expect(entry['ticket_url']).to be_nil
    end
  end

  describe 'POST /api/plus/time_sessions/active' do
    it 'starts an active session defaulting occurred_on and start_time to user timezone now' do
      travel_to(Time.find_zone!('Europe/Berlin').local(2026, 12, 8, 10, 42, 0)) do
        post '/api/plus/time_sessions/active',
             params: { organisation_id: organisation.id, project_id: project.id, ticket_id: ticket.id,
                       description: 'Started debugging' },
             as: :json
      end

      expect(response).to have_http_status(:created)
      item = response.parsed_body['active_time_session']
      expect(item['occurred_on']).to eq('2026-12-08')
      expect(item['start_time']).to eq('10:42')
      expect(item['description']).to eq('Started debugging')
      expect(item['ticket_id']).to eq(ticket.id)
    end

    it 'supports meeting subjects and custom start_time' do
      post '/api/plus/time_sessions/active',
           params: { organisation_id: organisation.id, project_id: project.id, meeting_id: meeting.id,
                     occurred_on: '2026-12-08', start_time: '08:30' },
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body.dig('active_time_session', 'meeting_id')).to eq(meeting.id)
      expect(response.parsed_body.dig('active_time_session', 'start_time')).to eq('08:30')
    end

    it 'returns 422 on invalid start_time or dual subject' do
      post '/api/plus/time_sessions/active',
           params: { organisation_id: organisation.id, project_id: project.id, start_time: '25:99' },
           as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      post '/api/plus/time_sessions/active',
           params: { organisation_id: organisation.id, project_id: project.id,
                     ticket_id: ticket.id, meeting_id: meeting.id },
           as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'returns 403 when user lacks time_sessions write access' do
      create_plus_time_permission(user: other_user, project: project, can_create_own: false, can_view_own: true)
      sign_in other_user

      post '/api/plus/time_sessions/active',
           params: { organisation_id: organisation.id, project_id: project.id },
           as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it 'returns 404 for a project in another organisation' do
      other_org = create(:organisation)
      foreign_project = ActsAsTenant.with_tenant(other_org) { create(:project, organisation: other_org) }

      post '/api/plus/time_sessions/active',
           params: { organisation_id: organisation.id, project_id: foreign_project.id },
           as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH, DELETE, and POST finish' do
    let!(:active) do
      Zeitenplus::ActiveTimeSession.create!(
        organisation: organisation, user: user, project: project, ticket: ticket,
        occurred_on: Date.new(2026, 12, 8), start_time: '09:00', description: 'In progress'
      )
    end

    it 'updates own active session and denies other users with 404' do
      patch "/api/plus/time_sessions/active/#{active.id}",
            params: { organisation_id: organisation.id, start_time: '09:15', description: 'Updated' },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(active.reload.start_time_string).to eq('09:15')
      expect(active.description).to eq('Updated')

      sign_in other_user
      patch "/api/plus/time_sessions/active/#{active.id}",
            params: { organisation_id: organisation.id, start_time: '09:30' },
            as: :json
      expect(response).to have_http_status(:not_found)
    end

    it 'destroys own active session and returns 404 for another user' do
      sign_in other_user
      delete "/api/plus/time_sessions/active/#{active.id}", params: { organisation_id: organisation.id }
      expect(response).to have_http_status(:not_found)

      sign_in user
      delete "/api/plus/time_sessions/active/#{active.id}", params: { organisation_id: organisation.id }
      expect(response).to have_http_status(:no_content)
      expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_nil
    end

    it 'finishes own active session into a real TimeSession and TimeSessionSpan' do
      post "/api/plus/time_sessions/active/#{active.id}/finish",
           params: {
             organisation_id: organisation.id,
             start_time: '09:00',
             end_time: '10:30',
             description: 'Done!'
           },
           as: :json

      expect(response).to have_http_status(:created)
      body = response.parsed_body
      expect(body['duration']).to eq(90)
      expect(body['start_time']).to eq('09:00')
      expect(body['end_time']).to eq('10:30')

      session = TimeSession.find(body['time_session_id'])
      expect(session.description).to eq('Done!')
      expect(session.plus_time_session_span.end_time.strftime('%H:%M')).to eq('10:30')
      expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_nil
    end

    it 'returns 422 and keeps active session when finish inputs are invalid' do
      post "/api/plus/time_sessions/active/#{active.id}/finish",
           params: { organisation_id: organisation.id, start_time: '10:00', end_time: '09:00' },
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_present
    end
  end
end
