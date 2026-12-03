# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the one tag rule plus REST and MCP+ share (R4 §1): the names
# are normalised like Taggable's, written like the web bulk change writes them,
# and an unusable name writes nothing.
RSpec.describe LalabasePlus::Tickets::TagChange do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      role = create(:role, organisation: organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
      create(:project_permission, user: user, project: project, tickets_access: :read_write)
    end
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  def parse(add: nil, remove: nil)
    described_class.parse(add: add, remove: remove)
  end

  describe '#write' do
    it 'adds a name, creating the organisation tag on first use' do
      in_org { parse(add: ['kst acme ops']).write(ticket: ticket, actor: user) }

      in_org do
        expect(ticket.reload.tag_list).to eq(['kst acme ops'])
        expect(Tag.where(organisation: organisation).pluck(:name)).to eq(['kst acme ops'])
      end
    end

    it 'normalises names like Taggable (lowercase, trimmed, blanks dropped, duplicates collapsed)' do
      in_org do
        parse(add: ['  KST ACME  ', '', 'kst acme', 'Zürich']).write(ticket: ticket, actor: user)
        expect(ticket.reload.tag_list.sort).to eq(['kst acme', 'zürich'])
      end
    end

    it 'removes a name the ticket carries and leaves the others' do
      in_org do
        ticket.tag_list = %w[alpha beta]
        parse(remove: ['alpha']).write(ticket: ticket, actor: user)
        expect(ticket.reload.tag_list).to eq(['beta'])
      end
    end

    it 'lets add win over remove for the same name, as the web bulk change does' do
      in_org do
        parse(add: ['alpha'], remove: ['alpha']).write(ticket: ticket, actor: user)
        expect(ticket.reload.tag_list).to eq(['alpha'])
      end
    end

    it 'is idempotent: adding what is there and removing what is not changes nothing' do
      in_org do
        parse(add: ['alpha']).write(ticket: ticket, actor: user)
        expect { parse(add: ['alpha']).write(ticket: ticket, actor: user) }
          .not_to(change { ticket.reload.tag_list })
        expect { parse(remove: ['nicht da']).write(ticket: ticket, actor: user) }
          .not_to(change { ticket.reload.tag_list })
        expect(ticket.reload.tag_list).to eq(['alpha'])
      end
    end

    it 'writes no ticket activity, exactly like the web bulk change' do
      in_org do
        other = create(:ticket, project: project, organisation: organisation, creator: user)
        before_bulk = Activity.where(trackable: other).count
        before_api = Activity.where(trackable: ticket).count

        Actors::ApplyTicketChanges.call(project: project, ticket_ids: [other.id],
                                        changes: [{ 'field' => 'tags', 'add' => ['web'] }],
                                        current_user: user)
        parse(add: ['api']).write(ticket: ticket, actor: user)

        expect(other.reload.tag_list).to eq(['web'])
        expect(ticket.reload.tag_list).to eq(['api'])
        expect(Activity.where(trackable: other).count).to eq(before_bulk)
        expect(Activity.where(trackable: ticket).count).to eq(before_api)
      end
    end
  end

  describe 'refusals' do
    it 'refuses a name with a comma without writing anything' do
      change = parse(add: ['kst, acme'])

      expect(change.refused?).to be(true)
      expect(change.refusal).to eq(:tag_invalid)
      expect { in_org { change.write(ticket: ticket, actor: user) } }.to raise_error(ArgumentError)
      in_org do
        expect(ticket.reload.tag_list).to be_empty
        expect(Tag.count).to eq(0)
      end
    end

    it 'refuses a name over the tag limit without writing anything' do
      change = parse(remove: ['x' * (Tag::MAX_NAME_LENGTH + 1)])

      expect(change.refusal).to eq(:tag_invalid)
      expect(change.refusal_details).to eq(problem: :too_long)
      expect(change.message).to include(Tag::MAX_NAME_LENGTH.to_s)
    end

    it 'refuses a malformed list' do
      change = parse(add: 'alpha')

      expect(change.refusal).to eq(:not_a_list)
      expect(change.refusal_details).to eq(list: :add)
    end
  end

  describe '.payload' do
    it 'answers id, number, title and the tags sorted by name' do
      in_org do
        parse(add: %w[zeta alpha]).write(ticket: ticket, actor: user)
        expect(described_class.payload(ticket.reload)).to eq(
          id: ticket.id, number: ticket.number, title: ticket.title, tags: %w[alpha zeta]
        )
      end
    end
  end
end
