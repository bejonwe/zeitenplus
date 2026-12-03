# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the one create-with-extras rule plus REST and MCP+ share (R7):
# the core create path, the project's status validation, the assignee rule and
# TagChange, all in one transaction. A refused status, assignee or tag creates
# nothing.
RSpec.describe LalabasePlus::Tickets::CreateWithExtras do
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

  def call_with(params)
    in_org { described_class.call(project: project, actor: user, params: params) }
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
        LalabasePlus::Tickets::TagChange.parse(add: params[:tags]).write(ticket: baseline, actor: user)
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
        expect(outcome.ticket.custom_attributes).not_to have_key('status')
        expect(outcome.ticket.assignees).to be_empty
        expect(outcome.ticket.tag_list).to be_empty
      end
    end
  end

  describe 'refusals' do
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
    it 'answers id, number, title, status, assignees and sorted tags' do
      ticket = call_with(title: 'Mit Extras', status: 'new', assignee_ids: ['me'],
                         tags: %w[zeta alpha]).ticket

      payload = in_org { described_class.payload(ticket, current_user: user) }

      expect(payload).to eq(
        id: ticket.id, number: ticket.number, title: 'Mit Extras', status: 'new',
        assignees: [{ id: user.id, name: user.display_name }], tags: %w[alpha zeta]
      )
    end
  end
end
