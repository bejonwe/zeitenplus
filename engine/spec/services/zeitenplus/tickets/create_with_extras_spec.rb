# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the one create-with-extras rule plus REST and MCP+ share (R7):
# the core create path, the project's status validation, the assignee rule and
# TagChange, all in one transaction. A refused status, assignee or tag creates
# nothing.
RSpec.describe Zeitenplus::Tickets::CreateWithExtras do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation) }
  let!(:status_definition) { create_status_definition(project) }
  let(:assignee) { create_plus_actor(organisation: organisation) }

  before do
    grant_ticket_access(user: user, project: project)
    grant_ticket_access(user: assignee, project: project)
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def call_with(params, token: nil, actor: user)
    in_org { described_class.call(project: project, actor: actor, params: params, token: token) }
  end

  describe '.call' do
    let(:params) do
      {
        title: 'Login bricht ab',
        summary: 'Kurzfassung',
        description: 'Der Login endet mit einem Fehler.',
        ticket_type: 'support',
        status: 'new',
        assignee_ids: ['me', assignee.id],
        tags: ['KST ACME', 'zürich']
      }
    end

    it 'creates the ticket with the same values as create plus the three changes' do
      baseline_project = create_plus_project(organisation)
      create_status_definition(baseline_project)
      grant_ticket_access(user: user, project: baseline_project)
      grant_ticket_access(user: assignee, project: baseline_project)

      in_org do
        result = Actors::SaveTicket.call(
          project: baseline_project,
          params: { title: params[:title], summary: params[:summary], ticket_type: params[:ticket_type],
                    content: params[:description] },
          current_user: user
        )
        baseline = result.resource
        Tickets::Change.parse({ status: 'new' }, actor: user).write(ticket: baseline, project: baseline_project)
        Tickets::Change.parse({ add_assignee_ids: ['me', assignee.id] }, actor: user)
                       .write(ticket: baseline, project: baseline_project)
        Zeitenplus::Tickets::TagChange.parse(add: params[:tags]).write(ticket: baseline, actor: user)
      end

      outcome = call_with(params)

      expect(outcome).to be_success
      created = outcome.ticket

      # Comparing two tickets' rich texts and assignees is two reads per
      # association on purpose; this is fixture comparison, not a page.
      Prosopite.pause do
        baseline = in_org { Ticket.find_by!(project: baseline_project, title: params[:title]) }

        expect(created.number).to eq(baseline.number)
        expect(created.title).to eq(baseline.title)
        expect(created.summary).to eq(baseline.summary)
        expect(created.ticket_type).to eq(baseline.ticket_type)
        expect(created.content&.body&.to_plain_text).to eq(baseline.content&.body&.to_plain_text)
        expect(created.custom_attributes['status']).to eq(baseline.custom_attributes['status'])
        expect(in_org { created.assignees.map(&:id).sort }).to eq(in_org { baseline.assignees.map(&:id).sort })
        expect(in_org { created.tag_list.sort }).to eq(in_org { baseline.tag_list.sort })
      end
      expect(in_org { created.tag_list.sort }).to eq(['kst acme', 'zürich'])
    end

    it 'records ONE creation activity and no status change entry' do
      outcome = call_with(params)

      in_org do
        actions = outcome.ticket.activities.pluck(:action)
        expect(actions.count('created')).to eq(1)
        expect(actions).not_to include('status_changed')
      end
    end

    it 'creates a ticket without extras when only the core fields are given' do
      outcome = call_with({ title: 'Ohne Extras' })

      expect(outcome).to be_success
      in_org do
        expect(outcome.ticket.parent_id).to be_nil
        expect(outcome.ticket.custom_attributes).not_to have_key('status')
        expect(outcome.ticket.assignees).to be_empty
        expect(outcome.ticket.tag_list).to be_empty
      end
    end

    it 'creates a sub-task under a parent in the same project and nested grandchildren' do
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent')

      child_outcome = call_with({ title: 'Child', parent_id: parent.id, status: 'new', tags: ['sub'] })
      expect(child_outcome).to be_success
      child = child_outcome.ticket

      grandchild_outcome = call_with({ title: 'Grandchild', parent_id: child.id.delete('-') })
      expect(grandchild_outcome).to be_success
      grandchild = grandchild_outcome.ticket

      in_org do
        expect(child.parent_id).to eq(parent.id)
        expect(parent.reload.children.pluck(:id)).to eq([child.id])
        expect(grandchild.parent_id).to eq(child.id)
      end
    end

    it 'creates a top-level ticket when parent_id is blank' do
      outcome = call_with({ title: 'Top level', parent_id: '  ' })

      expect(outcome).to be_success
      expect(outcome.ticket.parent_id).to be_nil
    end
  end

  describe 'refusals' do
    it 'refuses a malformed parent_id and creates nothing' do
      bad_string = call_with({ title: 'Kaputt', parent_id: 'keine-uuid', tags: ['sub'] })
      bad_type = call_with({ title: 'Kaputt', parent_id: ['not-a-string'], tags: ['sub'] })

      [bad_string, bad_type].each do |outcome|
        expect(outcome.failure).to eq(:parent_invalid)
        expect(outcome.messages).to eq([I18n.t('zeitenplus.tickets.create_with_extras.parent_invalid')])
      end
      in_org do
        expect(Ticket.count).to eq(0)
        expect(Tag.count).to eq(0)
      end
    end

    it 'refuses missing, foreign-project, foreign-org, out-of-reach, and unreadable parents identically' do
      sibling_project = create_plus_project(organisation)
      sibling_parent = create_plus_ticket(project: sibling_project, creator: user)

      foreign_org = create(:organisation)
      foreign_user = create_plus_actor(organisation: foreign_org)
      foreign_project = create_plus_project(foreign_org)
      foreign_parent = create_plus_ticket(project: foreign_project, creator: foreign_user)

      same_project_parent = create_plus_ticket(project: project, creator: user)
      limited_token = create_plus_project_token(user: user, organisation: organisation,
                                                projects: [sibling_project], read_only: false)
      no_read_user = create_plus_actor(organisation: organisation)
      grant_ticket_access(user: no_read_user, project: project, access: :no_access)

      outcomes = [
        call_with({ title: 'Missing', parent_id: SecureRandom.uuid, tags: ['leak'] }),
        call_with({ title: 'Sibling', parent_id: sibling_parent.id, tags: ['leak'] }),
        call_with({ title: 'Foreign', parent_id: foreign_parent.id, tags: ['leak'] }),
        call_with({ title: 'Out of reach', parent_id: same_project_parent.id, tags: ['leak'] },
                  token: limited_token),
        call_with({ title: 'Unreadable', parent_id: same_project_parent.id, tags: ['leak'] },
                  actor: no_read_user)
      ]

      expect(outcomes.map(&:failure).uniq).to eq([:parent_not_found])
      expect(outcomes.map(&:messages).uniq).to eq([[I18n.t('zeitenplus.tickets.create_with_extras.parent_not_found')]])
      in_org do
        expect(project.tickets.where.not(id: same_project_parent.id)).to be_empty
        expect(Tag.count).to eq(0)
      end
    end

    it 'checks parent_id before answering a replayed external ref' do
      refs = [{ kind: 'email_message_id', value: '<replay@example.org>' }]
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
      other_parent = create_plus_ticket(project: project, creator: user, title: 'Other parent')
      sibling_parent = create_plus_ticket(project: create_plus_project(organisation), creator: user)
      original = call_with({ title: 'Original', parent_id: parent.id, external_refs: refs }).ticket

      malformed = call_with({ title: 'Replay', parent_id: 'keine-uuid', external_refs: refs })
      foreign = call_with({ title: 'Replay', parent_id: sibling_parent.id, external_refs: refs })
      mismatch = call_with({ title: 'Replay', parent_id: other_parent.id, external_refs: refs })
      same = call_with({ title: 'Replay', parent_id: parent.id.delete('-'), external_refs: refs })
      without_parent = call_with({ title: 'Replay', external_refs: refs })

      expect(malformed.failure).to eq(:parent_invalid)
      expect(foreign.failure).to eq(:parent_not_found)
      expect(mismatch.failure).to eq(:parent_mismatch)
      expect(mismatch.messages).to eq([I18n.t('zeitenplus.tickets.create_with_extras.parent_mismatch')])
      [same, without_parent].each do |outcome|
        expect(outcome).to be_deduplicated
        expect(outcome.ticket).to eq(original)
      end
      in_org { expect(project.tickets.count).to eq(3) }
    end

    it 'rolls back the sub-task when status, tag, external_ref, or core create fails' do
      parent = create_plus_ticket(project: project, creator: user)

      bad_status = call_with({ title: 'Fail status', parent_id: parent.id, status: 'nicht_erlaubt' })
      bad_tag = call_with({ title: 'Fail tag', parent_id: parent.id, tags: ['kst, acme'] })
      bad_ref = call_with({ title: 'Fail ref', parent_id: parent.id, external_refs: [{ kind: '', value: 'x' }] })
      bad_title = call_with({ title: '', parent_id: parent.id, status: 'new', tags: ['kst acme'] })

      expect(bad_status.failure).to eq(:status_not_allowed)
      expect(bad_tag.failure).to eq(:tag_invalid)
      expect(bad_ref.failure).to eq(:external_ref_invalid)
      expect(bad_title.failure).to eq(:create_failed)

      in_org do
        expect(Ticket.count).to eq(1)
        expect(Tag.count).to eq(0)
      end
    end
    it 'refuses a status the project does not offer and creates nothing' do
      outcome = call_with({ title: 'Kaputt', status: 'nicht_erlaubt' })

      expect(outcome.failure).to eq(:status_not_allowed)
      expect(outcome.messages.join).to be_present
      in_org { expect(Ticket.count).to eq(0) }
    end

    it 'refuses an assignee who may not be assigned and creates nothing' do
      stranger = create(:user)

      outcome = call_with({ title: 'Kaputt', assignee_ids: [stranger.id] })

      expect(outcome.failure).to eq(:assignee_not_allowed)
      in_org { expect(Ticket.count).to eq(0) }
    end

    it 'refuses a malformed assignee id and creates nothing' do
      outcome = call_with({ title: 'Kaputt', assignee_ids: ['keine-uuid'] })

      expect(outcome.failure).to eq(:assignee_not_allowed)
      in_org { expect(Ticket.count).to eq(0) }
    end

    it 'refuses an invalid tag name and creates nothing' do
      outcome = call_with({ title: 'Kaputt', tags: ['kst, acme'] })

      expect(outcome.failure).to eq(:tag_invalid)
      expect(outcome.messages.join).to be_present
      in_org do
        expect(Ticket.count).to eq(0)
        expect(Tag.count).to eq(0)
      end
    end

    it 'leaves nothing behind when the core create fails' do
      outcome = call_with({ title: '', status: 'new', tags: ['kst acme'] })

      expect(outcome.failure).to eq(:create_failed)
      in_org do
        expect(Ticket.count).to eq(0)
        expect(Tag.count).to eq(0)
      end
    end
  end

  describe '.payload' do
    it 'answers id, number, title, status, parent_id, assignees and sorted tags' do
      parent = call_with({ title: 'Parent', status: 'new' }).ticket
      ticket = call_with({ title: 'Mit Extras', status: 'new', assignee_ids: ['me'],
                           tags: %w[zeta alpha] }).ticket
      child = call_with({ title: 'Sub', parent_id: parent.id, status: 'new' }).ticket

      payload = in_org { described_class.payload(ticket, current_user: user) }
      child_payload = in_org { described_class.payload(child, current_user: user) }

      expect(payload).to eq(
        id: ticket.id, number: ticket.number, title: 'Mit Extras', status: 'new', parent_id: nil,
        assignees: [{ id: user.id, name: user.display_name }], tags: %w[alpha zeta]
      )
      expect(child_payload[:parent_id]).to eq(parent.id)
    end
  end
end
