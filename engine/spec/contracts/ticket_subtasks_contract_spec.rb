# frozen_string_literal: true

require_relative '../engine_helper'

# Contract specs pinning the core sub-task surfaces that Zeiten+ relies on:
# Ticket associations/validations, Actors::SaveTicket parent_id support,
# Tickets::Serializer#summary, Tickets::SubtaskCountsCache, Tickets::Ancestry,
# and Tickets::ReadableForToken.
RSpec.describe 'ticket sub-tasks core contract' do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:status_options) do
    [
      { 'value' => 'open', 'labels' => { 'de' => 'Offen', 'en' => 'Open' },
        'color' => '#3B82F6', 'system_functions' => ['is_open'] },
      { 'value' => 'done', 'labels' => { 'de' => 'Erledigt', 'en' => 'Done' },
        'color' => '#10B981', 'system_functions' => ['is_completed'] }
    ]
  end

  before do
    create_status_definition(project, options: status_options)
    grant_ticket_access(user: user, project: project)
  end

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  it 'exposes parent_id, parent/children associations, ordered_by_number, and parent invariants on Ticket' do
    expect(Ticket.column_names).to include('parent_id')
    expect(Ticket.reflect_on_association(:parent)).not_to be_nil
    expect(Ticket.reflect_on_association(:children)).not_to be_nil
    expect(Ticket).to respond_to(:ordered_by_number)

    in_org do
      parent = create(:ticket, project: project, organisation: organisation, creator: user)
      child = create(:ticket, project: project, organisation: organisation, creator: user, parent: parent)
      other = create(:ticket, project: project, organisation: organisation, creator: user)

      expect(parent.children.ordered_by_number.pluck(:id)).to eq([child.id])

      # parent_unchanged forbids changing parent_id on update
      expect(child.update(parent_id: other.id)).to be(false)
      expect(child.errors[:parent_id]).not_to be_empty

      # parent_loadable_and_same_project rejects parents in another project
      sibling_project = create(:project, organisation: organisation)
      sibling_parent = create(:ticket, project: sibling_project, organisation: organisation, creator: user)
      cross_project_child = project.tickets.build(title: 'Invalid', creator: user, parent_id: sibling_parent.id)
      expect(cross_project_child.valid?).to be(false)
      expect(cross_project_child.errors[:parent_id]).not_to be_empty
    end
  end

  it 'accepts parent_id through Actors::SaveTicket and serializes parent_id in Tickets::Serializer#summary' do
    in_org do
      parent = create(:ticket, project: project, organisation: organisation, creator: user)
      result = Actors::SaveTicket.call(
        project: project,
        params: { title: 'Actor child', parent_id: parent.id },
        current_user: user
      )

      expect(result).to be_success
      child = result.resource
      expect(child.parent_id).to eq(parent.id)

      summary = Tickets::Serializer.new(current_user: user).summary(child)
      expect(summary[:parent_id]).to eq(parent.id)
    end
  end

  it 'computes direct subtask counts, ancestry, and token-scoped readability via core services' do
    token = create_plus_token(user: user, organisation: organisation)

    in_org do
      root = create(:ticket, project: project, organisation: organisation, creator: user)
      parent = create(:ticket, project: project, organisation: organisation, creator: user, parent: root)
      done_child = create(:ticket, project: project, organisation: organisation, creator: user,
                                   parent: parent, custom_attributes: { 'status' => 'done' })
      open_child = create(:ticket, project: project, organisation: organisation, creator: user,
                                   parent: parent, custom_attributes: { 'status' => 'open' })

      cache = Tickets::SubtaskCountsCache.new
      cache.preload([parent, done_child, open_child])
      expect(cache.fetch(parent)).to eq(done: 1, total: 2)
      expect(cache.fetch(done_child)).to eq(done: 0, total: 0)

      ancestors = Tickets::Ancestry.call(ticket: done_child)
      expect(ancestors.map { |a| [a.id, a.number, a.project_id] }).to eq([
                                                                           [root.id, root.number, project.id],
                                                                           [parent.id, parent.number, project.id]
                                                                         ])

      readable = Tickets::ReadableForToken.call(
        user: user,
        organisation: organisation,
        relation: project.tickets.where(parent_id: parent.id),
        token: token
      )
      expect(readable.pluck(:id)).to contain_exactly(done_child.id, open_child.id)
    end
  end
end
