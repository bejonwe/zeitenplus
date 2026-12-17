# frozen_string_literal: true

require_relative '../../../engine_helper'

# R6 over REST: GET /api/plus/v1/time_sessions, GET/PATCH/DELETE .../:id.
# Visibility, filters and totals are the Listing's (unit-specified); these specs
# prove the endpoints wire it, and pin the write guards, the creator rule and the
# tenant boundary.
RSpec.describe 'Plus API time sessions', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:foreign_user) { create_plus_actor(organisation: other_organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:other_project) { create_plus_project(organisation: organisation) }
  let(:foreign_project) { create_plus_project(organisation: other_organisation) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(token).merge('Content-Type' => 'application/json') }
  let(:colleague_token) { create_plus_token(user: colleague, organisation: organisation, read_only: false) }

  let!(:permission) do
    create_plus_time_permission(user: user, project: project, can_view_all: true,
                                can_edit_all: true, can_delete_all: true)
  end

  let!(:own) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-11-05'),
                             duration: 60, description: 'own November')
  end
  let!(:colleagues) do
    create_plus_time_session(project: project, creator: colleague, occurred_on: Time.zone.parse('2026-11-06'),
                             duration: 30, description: 'colleague November')
  end
  let!(:december) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-12-02'),
                             duration: 45, description: 'own December')
  end
  let!(:billed) do
    create_plus_time_session(project: project, creator: user, occurred_on: Time.zone.parse('2026-11-20'),
                             duration: 120, billed: true, description: 'already billed')
  end
  let!(:other_project_session) do
    create_plus_time_session(project: other_project, creator: user, occurred_on: Time.zone.parse('2026-11-07'),
                             duration: 15, description: 'other project')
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

  def list(params = {})
    get '/api/plus/v1/time_sessions', params: params, headers: headers
  end

  def get_session(id, with: token)
    get "/api/plus/v1/time_sessions/#{id}", headers: plus_auth_headers(with)
  end

  def update_session(id, with: token, **attributes)
    patch "/api/plus/v1/time_sessions/#{id}",
          params: { time_session: attributes },
          headers: plus_auth_headers(with).merge('Content-Type' => 'application/json'),
          as: :json
  end

  def delete_session(id, with: token)
    delete "/api/plus/v1/time_sessions/#{id}", headers: plus_auth_headers(with)
  end

  def row_ids
    json_body['data'].map { |row| row['id'] }
  end

  describe 'GET /api/plus/v1/time_sessions' do
    it 'answers the core serializer row shape and a meta block with the total minutes' do
      list(from: '2026-11-01', to: '2026-11-30', project_id: project.id)

      expect(response).to have_http_status(:ok)
      expect(json_body['data'].first.keys).to match_array(
        %w[id ticket_id creator occurred_on duration_minutes description customer_description billed billed_at
           created_at tags start_time end_time invoice_number billing_id]
      )
      expect(json_body.dig('meta', 'total')).to eq(3)
      expect(json_body.dig('meta', 'total_minutes')).to eq(60 + 30 + 120)
      expect(json_body.dig('meta', 'page')).to eq(1)
    end

    it 'narrows the rows and the total by the same filters as the web list' do
      list(from: '2026-11-01', to: '2026-11-30', project_id: project.id, creator: 'me', billed: 'false')

      expect(row_ids).to contain_exactly(own.id)
      expect(json_body.dig('meta', 'total_minutes')).to eq(60)
    end

    it 'accepts a tag filter' do
      tag = ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation, name: 'acme') }
      ActsAsTenant.with_tenant(organisation) { create(:tagging, tag: tag, taggable: own) }

      list(tag: 'acme')

      expect(row_ids).to contain_exactly(own.id)
    end

    it 'caps per_page at 100' do
      list(per_page: 500)

      expect(json_body.dig('meta', 'per_page')).to eq(100)
    end

    it 'never lists a row of another organisation' do
      list

      expect(row_ids).not_to include(foreign.id)
    end

    it 'refuses an unusable filter instead of ignoring it' do
      list(billed: 'maybe')

      expect(response).to have_http_status(:bad_request)
      expect(json_body).to include('error' => 'bad_request', 'code' => 'invalid_input')
    end
  end

  describe 'GET /api/plus/v1/time_sessions/:id' do
    it 'answers one entry' do
      get_session(own.id)

      expect(response).to have_http_status(:ok)
      expect(json_body.dig('data', 'id')).to eq(own.id)
    end

    it 'answers 404 for another organisation, also with a well-formed id' do
      get_session(foreign.id)

      expect(response).to have_http_status(:not_found)
      expect(json_body).to include('error' => 'not_found')
    end

    it 'answers 404 for a project outside the token reach' do
      restricted = create_plus_token(user: user, organisation: organisation, projects: [project])

      get_session(other_project_session.id, with: restricted)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH /api/plus/v1/time_sessions/:id' do
    it 'updates the allowed fields through the actor' do
      target = create_plus_ticket(project: project, creator: user)

      update_session(own.id, occurred_on: '2026-11-25', duration_minutes: 90,
                             description: 'corrected', customer_description: 'for the customer',
                             ticket_id: target.id)

      expect(response).to have_http_status(:ok)
      own.reload
      expect(own.duration).to eq(90)
      expect(own.occurred_on).to eq(Time.zone.parse('2026-11-25'))
      expect(own.description).to eq('corrected')
      expect(own.customer_description).to eq('for the customer')
      expect(own.ticket_id).to eq(target.id)
    end

    it 'leaves a field it was not given unchanged' do
      original_day = own.occurred_on

      update_session(own.id, description: 'only the text')

      expect(response).to have_http_status(:ok)
      own.reload
      expect(own.description).to eq('only the text')
      expect(own.duration).to eq(60)
      expect(own.occurred_on).to eq(original_day)
    end

    it 'refuses a ticket of another project with use_move_or_rebook' do
      elsewhere = create_plus_ticket(project: other_project, creator: user)

      update_session(own.id, ticket_id: elsewhere.id)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'use_move_or_rebook', 'reason' => 'use_move_or_rebook')
      expect(own.reload.ticket_id).to be_nil
    end

    it 'refuses an unknown ticket' do
      update_session(own.id, ticket_id: SecureRandom.uuid)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'ticket_not_found')
    end

    it 'refuses an invalid duration without writing' do
      update_session(own.id, duration_minutes: 0)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'validation_failed')
      expect(own.reload.duration).to eq(60)
    end

    it 'refuses a billed entry with billed, and changes nothing' do
      update_session(billed.id, duration_minutes: 30, description: 'no')

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'billed', 'reason' => 'billed')
      billed.reload
      expect(billed.duration).to eq(120)
      expect(billed.description).to eq('already billed')
    end

    it 'refuses somebody else\'s entry without the edit-all right' do
      update_session(own.id, duration_minutes: 15, with: colleague_token)

      expect(response).to have_http_status(:forbidden)
      expect(own.reload.duration).to eq(60)
    end

    it 'refuses a read-only token' do
      read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

      update_session(own.id, duration_minutes: 30, with: read_only)

      expect(response).to have_http_status(:forbidden)
      expect(json_body).to include('code' => 'read_only')
      expect(own.reload.duration).to eq(60)
    end

    it 'refuses another organisation with 404' do
      update_session(foreign.id, duration_minutes: 30)

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.duration).to eq(90)
    end

    it 'replays a repeated Idempotency-Key instead of writing twice' do
      key = 'plus-time-update-1'
      update_session_with_key = lambda do
        patch "/api/plus/v1/time_sessions/#{own.id}",
              params: { time_session: { duration_minutes: 75 } },
              headers: plus_auth_headers(token).merge('Content-Type' => 'application/json',
                                                      'Idempotency-Key' => key),
              as: :json
      end

      update_session_with_key.call
      first = json_body
      own.reload
      changed_at = own.updated_at

      update_session_with_key.call

      expect(json_body).to eq(first)
      expect(own.reload.updated_at).to eq(changed_at)
    end
  end

  describe 'DELETE /api/plus/v1/time_sessions/:id' do
    it 'soft-deletes the entry: it disappears from the list but the row is kept' do
      delete_session(own.id)

      expect(response).to have_http_status(:ok)
      expect(json_body.dig('data', 'deleted')).to be(true)
      expect(TimeSession.unscoped.find(own.id).deleted_at).to be_present

      list
      expect(row_ids).not_to include(own.id)

      get_session(own.id)
      expect(response).to have_http_status(:not_found)
    end

    it 'refuses a billed entry with billed and keeps it' do
      delete_session(billed.id)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body).to include('error' => 'billed')
      expect(billed.reload.deleted_at).to be_nil
    end

    it 'refuses somebody else\'s entry without the delete-all right' do
      delete_session(own.id, with: colleague_token)

      expect(response).to have_http_status(:forbidden)
      expect(own.reload.deleted_at).to be_nil
    end

    it 'refuses another organisation with 404' do
      delete_session(foreign.id)

      expect(response).to have_http_status(:not_found)
      expect(foreign.reload.deleted_at).to be_nil
    end

    it 'refuses a read-only token' do
      read_only = create_plus_token(user: user, organisation: organisation, read_only: true)

      delete_session(own.id, with: read_only)

      expect(response).to have_http_status(:forbidden)
      expect(json_body).to include('code' => 'read_only')
      expect(own.reload.deleted_at).to be_nil
    end
  end
end
