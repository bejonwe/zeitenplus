# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the plus time-entry reader (R6 §1). The REST list and the MCP+
# list both call this object, so its filters, visibility and totals are pinned
# here; the request specs only prove the surfaces use it.
RSpec.describe LalabasePlus::TimeSessions::Listing do
  include PlusApiHelpers

  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:viewer) { create_plus_actor(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:other_project) { create_plus_project(organisation: organisation) }
  let(:foreign_user) { create_plus_actor(organisation: other_organisation) }
  let(:foreign_project) { create_plus_project(organisation: other_organisation) }
  let(:token) { create_plus_token(user: viewer, organisation: organisation) }
  let(:reach) { token.reach }

  let(:ticket) { create_plus_ticket(project: project, creator: viewer) }

  let!(:own_november) do
    create_plus_time_session(project: project, creator: viewer, occurred_on: Time.zone.parse('2026-11-05'),
                             duration: 60, description: 'own November')
  end
  let!(:colleague_november) do
    create_plus_time_session(project: project, creator: colleague, occurred_on: Time.zone.parse('2026-11-06'),
                             duration: 30, description: 'colleague November')
  end
  let!(:own_december) do
    create_plus_time_session(project: project, creator: viewer, occurred_on: Time.zone.parse('2026-12-02'),
                             duration: 45, description: 'own December')
  end
  let!(:billed_november) do
    create_plus_time_session(project: project, creator: viewer, occurred_on: Time.zone.parse('2026-11-20'),
                             duration: 120, billed: true, description: 'already billed')
  end
  let!(:ticket_session) do
    create_plus_time_session(project: project, creator: colleague, ticket: ticket,
                             occurred_on: Time.zone.parse('2026-11-16'), duration: 10,
                             description: 'on the tagged ticket')
  end
  let!(:other_project_session) do
    create_plus_time_session(project: other_project, creator: viewer, occurred_on: Time.zone.parse('2026-11-07'),
                             duration: 15, description: 'other project')
  end
  let!(:foreign_session) do
    create_plus_time_session(project: foreign_project, creator: foreign_user,
                             occurred_on: Time.zone.parse('2026-11-08'), duration: 90,
                             description: 'another organisation')
  end

  let(:tag) { ActsAsTenant.with_tenant(organisation) { create(:tag, organisation: organisation, name: 'acme') } }

  before do
    create_plus_time_permission(user: viewer, project: project, can_view_all: true)
    create_plus_time_permission(user: viewer, project: other_project, can_view_all: true)
    create_plus_time_permission(user: colleague, project: project, can_view_all: true)
    ActsAsTenant.with_tenant(organisation) do
      create(:tagging, tag: tag, taggable: own_november)
      create(:tagging, tag: tag, taggable: ticket)
    end
  end

  def listing(**filters)
    described_class.call(user: viewer, reach: reach, **filters)
  end

  def ids(page)
    page.rows.map(&:id)
  end

  describe 'visibility' do
    it 'returns the rows the viewer may see, and neither another organisation nor a forbidden project' do
      expect(ids(listing)).to contain_exactly(own_november.id, colleague_november.id, own_december.id,
                                              billed_november.id, ticket_session.id, other_project_session.id)
      expect(ids(listing)).not_to include(foreign_session.id)
    end

    it 'shows a project the viewer has no time permission in to nobody' do
      ActsAsTenant.with_tenant(organisation) do
        viewer.time_session_permissions.find_by!(project: other_project).destroy!
      end

      expect(ids(listing)).not_to include(other_project_session.id)
    end

    it 'narrows a can_view_own viewer to their own rows' do
      ActsAsTenant.with_tenant(organisation) do
        viewer.time_session_permissions.find_by!(project: project).update!(can_view_all: false, can_view_own: true)
      end

      expect(ids(listing(project_id: project.id))).to contain_exactly(own_november.id, own_december.id,
                                                                      billed_november.id)
    end
  end

  describe 'filters' do
    it 'narrows from and to inclusively' do
      result = listing(from: '2026-11-05', to: '2026-11-06')

      expect(ids(result)).to contain_exactly(own_november.id, colleague_november.id)
    end

    it 'narrows by project' do
      expect(ids(listing(project_id: other_project.id))).to contain_exactly(other_project_session.id)
    end

    it 'narrows by ticket' do
      expect(ids(listing(ticket_id: ticket.id))).to contain_exactly(ticket_session.id)
    end

    it 'narrows by tag, on the booking and on its ticket' do
      expect(ids(listing(tag: 'acme'))).to contain_exactly(own_november.id, ticket_session.id)
    end

    it 'accepts the tag normalisation of the tag model' do
      expect(ids(listing(tag: ' ACME '))).to contain_exactly(own_november.id, ticket_session.id)
    end

    it 'accepts a tag UUID' do
      expect(ids(listing(tag: tag.id))).to contain_exactly(own_november.id, ticket_session.id)
    end

    it 'returns nothing for an unknown tag instead of ignoring the filter' do
      expect(ids(listing(tag: 'does-not-exist'))).to be_empty
    end

    it 'narrows creator=me to the viewer and leaves creator=all as visibility allows' do
      expect(ids(listing(creator: 'me', project_id: project.id)))
        .to contain_exactly(own_november.id, own_december.id, billed_november.id)
      expect(ids(listing(creator: 'all', project_id: project.id, billed: 'any')))
        .to contain_exactly(own_november.id, colleague_november.id, own_december.id, billed_november.id,
                            ticket_session.id)
    end

    it 'narrows billed=true, billed=false and leaves billed=any unfiltered' do
      expect(ids(listing(billed: 'true'))).to contain_exactly(billed_november.id)
      expect(ids(listing(billed: 'false'))).not_to include(billed_november.id)
      expect(ids(listing(billed: 'any'))).to include(billed_november.id)
    end

    it 'combines filters with AND' do
      result = listing(from: '2026-11-01', to: '2026-11-30', project_id: project.id,
                       creator: 'me', billed: 'false')

      expect(ids(result)).to contain_exactly(own_november.id)
    end
  end

  describe 'meta' do
    it 'counts and sums the whole filtered set, not only the page' do
      result = listing(from: '2026-11-01', to: '2026-11-30', project_id: project.id,
                       per_page: 2, page: 1)

      expect(result.rows.size).to eq(2)
      expect(result.total).to eq(4)
      expect(result.total_minutes).to eq(60 + 30 + 10 + 120)
    end

    it 'caps per_page at 100' do
      template = { project: project, creator: viewer, occurred_on: Time.zone.parse('2026-11-01'),
                   duration: 1 }
      101.times { create_plus_time_session(**template) }

      result = listing(per_page: 500)

      expect(result.per_page).to eq(100)
      expect(result.rows.size).to eq(100)
      expect(result.total).to eq(101 + 6) # the fixtures above plus the 101 new rows
    end

    it 'answers the second page' do
      first = listing(from: '2026-11-01', to: '2026-11-30', project_id: project.id, per_page: 2, page: 1)
      second = listing(from: '2026-11-01', to: '2026-11-30', project_id: project.id, per_page: 2, page: 2)

      expect(second.rows.map(&:id) & first.rows.map(&:id)).to be_empty
      expect(second.page).to eq(2)
    end
  end

  describe 'invalid input' do
    {
      from: '05.11.2026',
      to: '2026-13-01',
      project_id: 'not-a-uuid',
      ticket_id: 'not-a-uuid',
      tag: ['acme'],
      creator: 'somebody',
      billed: 'maybe'
    }.each do |key, value|
      it "refuses #{key}=#{value.inspect} instead of dropping the filter" do
        expect { listing(key => value) }.to raise_error(described_class::InvalidArgument)
      end
    end
  end

  describe 'parity with the web Zeiten query' do
    it 'returns exactly the ids the web list returns for the same filters' do
      web_ids = ActsAsTenant.with_tenant(organisation) do
        base = TimeSession.where(organisation_id: organisation.id)
        scoped = TimeSessionPolicy::Scope.new(viewer, base).resolve
        TimeSessionFilterService.new(
          base_query: scoped, project_id_filter: project.id,
          start_date: '2026-11-01', end_date: '2026-11-30', creator_id: viewer.id
        ).call.order(occurred_on: :desc, id: :desc).pluck(:id)
      end

      result = listing(from: '2026-11-01', to: '2026-11-30', project_id: project.id, creator: 'me')

      expect(result.rows.map(&:id)).to eq(web_ids)
    end
  end
end
