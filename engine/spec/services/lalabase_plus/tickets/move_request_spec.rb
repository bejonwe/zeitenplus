# frozen_string_literal: true

require_relative '../../../engine_helper'

# R5 — the move rule between the two surfaces. It resolves the target inside the
# ticket's organisation and the token's reach and delegates the write to the
# core actor; the refusal vocabulary is pinned here, once.
RSpec.describe LalabasePlus::Tickets::MoveRequest, type: :service do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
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

  def in_tenant(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def request(target = target_project, reach: nil)
    in_tenant do
      described_class.new(ticket: ticket, target_project_id: target&.id, current_user: user, reach: reach)
    end
  end

  describe '#preflight' do
    it 'reports the impact, including the time entries that would move' do
      in_tenant do
        create(:time_session, ticket: ticket, project: source_project, organisation: organisation, creator: user)
      end

      outcome = in_tenant { request.preflight }

      expect(outcome).to be_success
      expect(outcome.impact[:new_number]).to eq(1)
      expect(outcome.impact[:time_sessions_count]).to eq(1)
      expect(outcome.target_project).to eq(target_project)
    end

    it 'refuses the current project instead of previewing a no-op' do
      outcome = in_tenant { request(source_project).preflight }

      expect(outcome.failure).to eq(:same_project)
      expect(outcome.impact).to be_nil
    end
  end

  describe '#call' do
    it 'moves the ticket and its time entries into the target project' do
      in_tenant do
        create(:time_session, ticket: ticket, project: source_project, organisation: organisation, creator: user)
      end

      outcome = in_tenant { request.call }

      expect(outcome).to be_success
      expect(outcome.ticket).to eq(ticket)
      expect(in_tenant { ticket.reload.project_id }).to eq(target_project.id)
      expect(in_tenant { TimeSession.where(ticket_id: ticket.id).pluck(:project_id).uniq })
        .to eq([target_project.id])
    end

    it 'refuses the current project and writes nothing' do
      outcome = in_tenant { request(source_project).call }

      expect(outcome.failure).to eq(:same_project)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end

    it 'refuses a ticket with a parent or sub-tasks with has_hierarchy' do
      in_tenant do
        create(:ticket, project: source_project, organisation: organisation, creator: user, parent: ticket)
      end

      outcome = in_tenant { request.call }

      expect(outcome.failure).to eq(:has_hierarchy)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end

    it 'maps the mover number race to conflict' do
      allow_any_instance_of(::Tickets::Mover).to receive(:call)
        .and_raise(::Tickets::Mover::Refused.with(:conflict, 'duplicate key'))

      outcome = in_tenant { request.call }

      expect(outcome.failure).to eq(:conflict)
    end

    it 'refuses a target in another organisation as not reachable' do
      foreign_project = ActsAsTenant.with_tenant(other_organisation) do
        create(:project, organisation: other_organisation)
      end

      outcome = in_tenant { request(foreign_project).call }

      expect(outcome.failure).to eq(:target_not_reachable)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end

    it 'refuses a target outside the token reach as not reachable' do
      reach = PersonalAccessToken::Reach.new(
        project_ids_by_organisation: { organisation.id => [source_project.id] }
      )

      outcome = in_tenant { request(target_project, reach: reach).call }

      expect(outcome.failure).to eq(:target_not_reachable)
    end

    it 'refuses a malformed target id without querying PostgreSQL' do
      outcome = in_tenant do
        described_class.new(ticket: ticket, target_project_id: 'not-a-uuid', current_user: user).call
      end

      expect(outcome.failure).to eq(:target_not_reachable)
    end
  end
end
