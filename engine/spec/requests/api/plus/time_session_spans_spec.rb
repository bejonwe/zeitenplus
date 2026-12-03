# frozen_string_literal: true

require_relative '../../../engine_helper'

# S7.4: the browser-session read routes behind the web enhancement. No personal
# access token — the normal login, the active membership and the tenant apply,
# and TimeSessionPolicy decides what is visible. A foreign or unknown id is a
# 404, exactly like a missing record.
RSpec.describe 'Plus time session spans', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
  end
  let!(:entry) do
    ActsAsTenant.with_tenant(organisation) do
      create(:time_session, organisation: organisation, project: project, creator: user,
                            duration: 90, occurred_on: Date.new(2026, 4, 1).in_time_zone,
                            description: 'Span route')
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      # The time-session factory already gave the creator a membership of the
      # project's organisation; promote that row instead of building a second.
      membership = Membership.find_by!(user: user, organisation: organisation)
      membership.update!(role: create(:admin_role, organisation: organisation), active: true)
    end
    ActsAsTenant.current_tenant = organisation
    sign_in user
  end

  after { ActsAsTenant.current_tenant = nil }

  def write_span(session, start_time: '14:00', end_time: '15:30')
    ActsAsTenant.with_tenant(session.organisation) do
      LalabasePlus::TimeSessionSpan.create!(
        time_session_id: session.id,
        start_time: start_time,
        end_time: end_time
      )
    end
  end

  describe 'GET /api/plus/time_sessions/:id/span' do
    it 'answers the span of one entry' do
      write_span(entry)

      get "/api/plus/time_sessions/#{entry.id}/span", params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        'time_session_id' => entry.id,
        'start_time' => '14:00',
        'end_time' => '15:30'
      )
    end

    it 'answers nulls for an entry without a span' do
      get "/api/plus/time_sessions/#{entry.id}/span", params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        'time_session_id' => entry.id,
        'start_time' => nil,
        'end_time' => nil
      )
    end

    it 'answers 404 for an entry of another organisation' do
      other_org = create(:organisation)
      foreign = ActsAsTenant.with_tenant(other_org) do
        create(:time_session, organisation: other_org,
                              project: create(:project, organisation: other_org),
                              creator: user, duration: 30,
                              occurred_on: Date.new(2026, 4, 1).in_time_zone)
      end

      get "/api/plus/time_sessions/#{foreign.id}/span", params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:not_found)
    end

    it 'answers 404 for an unknown id' do
      get "/api/plus/time_sessions/#{SecureRandom.uuid}/span", params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:not_found)
    end

    it 'requires a signed-in browser session' do
      sign_out user

      get "/api/plus/time_sessions/#{entry.id}/span", params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:redirect)
    end
  end

  describe 'GET /api/plus/time_sessions/spans' do
    it 'answers one page of spans in one request, leaving ids without a span out' do
      other = ActsAsTenant.with_tenant(organisation) do
        create(:time_session, organisation: organisation, project: project, creator: user,
                              duration: 60, occurred_on: Date.new(2026, 4, 1).in_time_zone)
      end
      write_span(entry)

      get '/api/plus/time_sessions/spans',
          params: { organisation_id: organisation.id, ids: [entry.id, other.id, SecureRandom.uuid].join(',') }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['spans']).to eq(
        entry.id => { 'start_time' => '14:00', 'end_time' => '15:30' }
      )
    end

    it 'answers an empty map without ids' do
      get '/api/plus/time_sessions/spans', params: { organisation_id: organisation.id }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq('spans' => {})
    end

    it 'omits entries of another organisation' do
      other_org = create(:organisation)
      foreign = ActsAsTenant.with_tenant(other_org) do
        create(:time_session, organisation: other_org,
                              project: create(:project, organisation: other_org),
                              creator: user, duration: 30,
                              occurred_on: Date.new(2026, 4, 1).in_time_zone)
      end
      write_span(foreign)
      write_span(entry)

      get '/api/plus/time_sessions/spans',
          params: { organisation_id: organisation.id, ids: [entry.id, foreign.id].join(',') }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['spans'].keys).to eq([entry.id])
    end
  end
end
