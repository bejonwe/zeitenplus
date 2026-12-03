# frozen_string_literal: true

require_relative '../../../engine_helper'

# R5 — the ticket move over /api/plus/v1. The rule and the actor are core
# (LalabasePlus::Tickets::MoveRequest over Actors::MoveTicket); these examples
# pin the two doors: the impact preview and the move, with the web move's
# authorization (TicketPolicy#move? on the source, tickets write on the target),
# the token's reach and the read-only gate.
RSpec.describe 'API Plus V1 ticket move', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) do
    user = create(:user)
    in_tenant do
      create(:membership, user: user, organisation: organisation,
                          role: create(:admin_role, organisation: organisation), active: true)
    end
    user
  end
  let(:source_project) { in_tenant { create(:project, organisation: organisation) } }
  let(:target_project) { in_tenant { create(:project, organisation: organisation) } }
  let!(:ticket) do
    in_tenant { create(:ticket, project: source_project, organisation: organisation, creator: user) }
  end
  let!(:time_session) do
    in_tenant do
      create(:time_session, ticket: ticket, project: source_project, organisation: organisation, creator: user)
    end
  end

  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_only_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }
  let(:headers) { plus_auth_headers(token) }

  def in_tenant(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def move!(target: target_project, with: token, key: nil)
    extra = key ? { 'Idempotency-Key' => key } : {}
    post "/api/plus/v1/tickets/#{ticket.id}/move",
         params: { target_project_id: target.id },
         headers: plus_auth_headers(with).merge(extra), as: :json
  end

  def preflight!(target: target_project, with: token)
    get "/api/plus/v1/tickets/#{ticket.id}/move_preflight",
        params: { target_project_id: target.id }, headers: plus_auth_headers(with)
  end

  def reload_ticket
    in_tenant { ticket.reload }
  end

  describe 'GET move_preflight' do
    it 'returns the mover impact without moving anything' do
      preflight!

      expect(response).to have_http_status(:ok)
      impact = json_body['data']
      expect(impact['new_number']).to eq(1)
      expect(impact['time_sessions_count']).to eq(1)
      expect(impact.keys).to include('lost_assignments', 'lost_subscriptions')
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'answers 404 for a target outside the token reach' do
      scoped = create_plus_token(user: user, organisation: organisation, read_only: false,
                                 projects: [source_project])

      preflight!(with: scoped)

      expect(response).to have_http_status(:not_found)
      expect(json_body['error']).to eq('not_found')
    end

    it 'answers 400 without a target project' do
      get "/api/plus/v1/tickets/#{ticket.id}/move_preflight", headers: headers

      expect(response).to have_http_status(:bad_request)
      expect(json_body['code']).to eq('invalid_input')
    end
  end

  describe 'POST move' do
    it 'moves the ticket and its time entries and answers with the new number and project' do
      move!

      expect(response).to have_http_status(:ok)
      data = json_body['data']
      moved = reload_ticket

      expect(moved.project_id).to eq(target_project.id)
      expect(data['number']).to eq(moved.number)
      expect(data['project']).to eq('id' => target_project.id, 'name' => target_project.name)
      expect(in_tenant { TimeSession.where(ticket_id: ticket.id).pluck(:project_id).uniq })
        .to eq([target_project.id])
    end

    it 'refuses the current project with same_project and writes nothing' do
      move!(target: source_project)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body).to include('error' => 'same_project', 'code' => 'refused', 'reason' => 'same_project')
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'refuses a ticket with sub-tasks with has_hierarchy and writes nothing' do
      in_tenant do
        create(:ticket, project: source_project, organisation: organisation, creator: user, parent: ticket)
      end

      move!

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body).to include('error' => 'has_hierarchy', 'code' => 'refused', 'reason' => 'has_hierarchy')
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'answers 404 for a target outside the token reach and writes nothing' do
      scoped = create_plus_token(user: user, organisation: organisation, read_only: false,
                                 projects: [source_project])

      move!(with: scoped)

      expect(response).to have_http_status(:not_found)
      expect(json_body['error']).to eq('not_found')
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'answers 404 for a target the caller may not write and writes nothing' do
      member = member_with_move_permission(target_access: false)
      member_token = create_plus_token(user: member, organisation: organisation, read_only: false)

      move!(with: member_token)

      expect(response).to have_http_status(:not_found)
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'answers 403 for a caller without the move permission' do
      member = member_with_move_permission(grant_move: false)
      member_token = create_plus_token(user: member, organisation: organisation, read_only: false)

      move!(with: member_token)

      expect(response).to have_http_status(:forbidden)
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'refuses a read-only token before anything is read' do
      move!(with: read_only_token)

      expect(response).to have_http_status(:forbidden)
      expect(json_body).to eq('error' => 'forbidden', 'code' => 'read_only')
      expect(reload_ticket.project_id).to eq(source_project.id)
    end

    it 'replays the first answer for a repeated Idempotency-Key' do
      move!(key: 'move-ticket-once')
      first = json_body

      move!(key: 'move-ticket-once')

      expect(response).to have_http_status(:ok)
      expect(json_body).to eq(first)
      expect(reload_ticket.project_id).to eq(target_project.id)
    end
  end

  # A non-admin member: project access on the source, and the role permission
  # (TicketsPolicy#move?) unless grant_move is false, plus target write access
  # unless target_access is false.
  def member_with_move_permission(grant_move: true, target_access: true)
    member = create(:user)
    in_tenant do
      role = create(:role, organisation: organisation)
      create(:permission, role: role, category: 'tickets', action: 'move_tickets', allowed: true) if grant_move
      create(:membership, user: member, organisation: organisation, role: role, active: true)
      create(:project_permission, user: member, project: source_project, tickets_access: :read_write)
      create(:project_permission, user: member, project: target_project, tickets_access: :read_write) if target_access
    end
    member
  end
end
