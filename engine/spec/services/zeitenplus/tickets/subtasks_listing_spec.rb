# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the shared sub-task listing rule (GET /api/plus/v1/tickets/:id/subtasks
# and MCP+ list_subtasks): direct children ordered by number, nested sub-task counts,
# parent progress, ancestry trail, pagination, and token/policy scoping.
RSpec.describe Zeitenplus::Tickets::SubtasksListing do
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
  let!(:status_definition) { create_status_definition(project, options: status_options) }

  before { grant_ticket_access(user: user, project: project) }

  after { ActsAsTenant.current_tenant = nil }

  def in_org(&) = ActsAsTenant.with_tenant(organisation, &)

  describe '.call and .payload' do
    it 'lists direct sub-tasks ordered by number with nested counts, progress, and ancestry' do
      grandparent = create_plus_ticket(project: project, creator: user, title: 'Grandparent')
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent', parent: grandparent)
      child1 = create_plus_ticket(project: project, creator: user, title: 'Child 1', parent: parent,
                                  custom_attributes: { 'status' => 'done' })
      child2 = create_plus_ticket(project: project, creator: user, title: 'Child 2', parent: parent,
                                  custom_attributes: { 'status' => 'open' })
      child3 = create_plus_ticket(project: project, creator: user, title: 'Child 3', parent: parent)
      # Nested grandchildren under child1 (excluded from direct data, counted in child1 subtasks)
      create_plus_ticket(project: project, creator: user, title: 'Grandchild A', parent: child1,
                         custom_attributes: { 'status' => 'done' })
      create_plus_ticket(project: project, creator: user, title: 'Grandchild B', parent: child1,
                         custom_attributes: { 'status' => 'open' })

      result = described_class.call(ticket: parent, current_user: user, token: nil)
      payload = described_class.payload(result, current_user: user)

      expect(payload[:data].map { |row| row[:id] }).to eq([child1.id, child2.id, child3.id])
      expect(payload[:data].map { |row| row[:number] }).to eq([child1.number, child2.number, child3.number])
      expect(payload[:data].first[:subtasks]).to eq(done: 1, total: 2)
      expect(payload[:data].second[:subtasks]).to eq(done: 0, total: 0)
      expect(payload[:data].first[:status_functions]).to eq(['is_completed'])

      expect(payload[:meta]).to eq(
        ticket: { id: parent.id, number: parent.number, title: 'Parent', parent_id: grandparent.id },
        ancestors: [{ id: grandparent.id, number: grandparent.number, project_id: project.id }],
        progress: { done: 1, total: 3, percent: 33 },
        page: 1,
        per_page: described_class::DEFAULT_PER_PAGE,
        total: 3
      )
    end

    it 'returns root-to-parent ancestors for deeper sub-tasks and [] for top-level tickets' do
      root = create_plus_ticket(project: project, creator: user, title: 'Root')
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent', parent: root)
      child = create_plus_ticket(project: project, creator: user, title: 'Child', parent: parent)

      root_payload = described_class.payload(described_class.call(ticket: root, current_user: user, token: nil), current_user: user)
      child_payload = described_class.payload(described_class.call(ticket: child, current_user: user, token: nil), current_user: user)

      expect(root_payload.dig(:meta, :ancestors)).to eq([])
      expect(child_payload.dig(:meta, :ancestors)).to eq([
                                                           { id: root.id, number: root.number, project_id: project.id },
                                                           { id: parent.id, number: parent.number, project_id: project.id }
                                                         ])
      expect(child_payload[:data]).to eq([])
      expect(child_payload.dig(:meta, :progress)).to eq(done: 0, total: 0, percent: 0)
    end

    it 'paginates direct sub-tasks and raises ListPaging::InvalidArgument for invalid paging' do
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
      children = Array.new(3) do |idx|
        create_plus_ticket(project: project, creator: user, title: "Child #{idx + 1}", parent: parent)
      end

      result = described_class.call(ticket: parent, current_user: user, token: nil, page: 2, per_page: 2)
      payload = described_class.payload(result, current_user: user)

      expect(payload[:data].map { |row| row[:id] }).to eq([children[2].id])
      expect(payload[:meta]).to include(page: 2, per_page: 2, total: 3)

      expect do
        described_class.call(ticket: parent, current_user: user, token: nil, page: ListPaging::MAX_PAGE + 1)
      end.to raise_error(ListPaging::InvalidArgument)
    end

    it 'returns no rows when the token reach or policy scope excludes the project' do
      parent = create_plus_ticket(project: project, creator: user, title: 'Parent')
      create_plus_ticket(project: project, creator: user, title: 'Child', parent: parent)

      other_project = create_plus_project(organisation)
      limited_token = create_plus_project_token(user: user, organisation: organisation, projects: [other_project])
      no_access_user = create_plus_actor(organisation: organisation)
      grant_ticket_access(user: no_access_user, project: project, access: :no_access)

      limited_result = described_class.call(ticket: parent, current_user: user, token: limited_token)
      no_access_result = described_class.call(ticket: parent, current_user: no_access_user, token: nil)

      expect(limited_result.rows).to be_empty
      expect(limited_result.total).to eq(0)
      expect(no_access_result.rows).to be_empty
      expect(no_access_result.total).to eq(0)
    end
  end
end
