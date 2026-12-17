# frozen_string_literal: true

require_relative '../../../engine_helper'

# The one billing rule behind POST /api/plus/v1/time_sessions/bill and MCP+
# bill_time_sessions. The surfaces are request-specified; this pins the rules
# themselves: the four Abrechnung branches, the billed/other-group guards, dry
# runs, all-or-nothing, the rights mirror of the web, and the reach.
RSpec.describe Zeitenplus::TimeSessions::Billing do
  include ActiveSupport::Testing::TimeHelpers

  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:admin) { create_plus_admin(organisation: organisation) }
  let(:admin_token) { create_plus_token(user: admin, organisation: organisation, read_only: false) }
  let(:colleague) { create_plus_actor(organisation: organisation) }

  let!(:first) { create_plus_time_session(project: project, creator: colleague, duration: 60) }
  let!(:second) { create_plus_time_session(project: project, creator: colleague, duration: 30) }

  after { ActsAsTenant.current_tenant = nil }

  # What each surface hands in: Pundit, raising on a denial.
  def pundit_for(user)
    lambda do |record, query|
      policy = Pundit.policy!(user, record)
      raise Pundit::NotAuthorizedError.new(query: query, record: record, policy: policy) unless policy.public_send(query)
    end
  end

  def bill(actor: admin, token: admin_token, **input)
    described_class.call(actor: actor, reach: token.reach, authorize: pundit_for(actor), **input)
  end

  def in_org(organisation_to_use = organisation, &block)
    ActsAsTenant.with_tenant(organisation_to_use, &block)
  end

  def create_group(**attributes)
    in_org { create(:time_session_group, organisation: organisation, creator: admin, **attributes) }
  end

  def put_in_group(group, *sessions)
    in_org { TimeSession.where(id: sessions.map(&:id)).update_all(time_session_group_id: group.id) }
  end

  def bill_group(group, invoice_number)
    in_org { TimeSessionGroupBillingService.mark_as_billed(group, invoice_number: invoice_number) }
  end

  def ids(*sessions)
    sessions.map(&:id)
  end

  def group_count
    in_org { TimeSessionGroup.count }
  end

  # The billing columns of several entries in ONE read (a reload per entry is
  # an N+1 Prosopite reports), keyed by id.
  def billing_state(*sessions)
    in_org do
      TimeSession.where(id: sessions.map(&:id))
                 .pluck(:id, :billed, :invoice_number, :time_session_group_id, :billed_at)
                 .to_h { |id, billed, invoice, group_id, at| [id, { billed:, invoice:, group_id:, on: at&.to_date }] }
    end
  end

  # The activities the web leaves when it bills an Abrechnung through the same
  # core actor (the billing-status modal), for comparison.
  def web_billing_activities(group, invoice_number)
    in_org do
      Actors::UpdateTimeSessionGroupBilling.call(
        group: group, params: { billed: 'true', invoice_number: invoice_number, billed_at: '2026-12-15' },
        current_user: admin
      )
      group.activities.pluck(:action)
    end
  end

  describe 'a new Abrechnung' do
    it 'creates it, assigns the entries and marks everything billed (created_and_billed)' do
      outcome = bill(invoice_number: 'RE-2026-1578', time_session_ids: ids(first, second), billed_on: '2026-12-15')

      expect(outcome).to be_success
      payload = outcome.payload
      expect(payload[:action]).to eq('created_and_billed')
      expect(payload[:dry_run]).to be(false)
      expect(payload[:other_session_ids]).to eq([])

      group = in_org { TimeSessionGroup.find_by!(invoice_number: 'RE-2026-1578') }
      expect(group).to have_attributes(name: 'RE-2026-1578', billed: true, creator_id: admin.id)
      expect(group.billed_at.to_date).to eq(Date.new(2026, 12, 15))
      expect(payload[:billing]).to eq(
        id: group.id, name: 'RE-2026-1578', invoice_number: 'RE-2026-1578', billed: true,
        billed_at: '2026-12-15', time_session_count: 2, total_minutes: 90
      )

      expect(billing_state(first, second).values).to all(
        eq(billed: true, invoice: 'RE-2026-1578', group_id: group.id, on: Date.new(2026, 12, 15))
      )
    end

    it 'answers one Zeiten+ row per requested id, in the caller order, after the write' do
      outcome = bill(invoice_number: 'RE-1', time_session_ids: ids(second, first))
      rows = outcome.payload[:time_sessions]
      group_id = outcome.payload.dig(:billing, :id)

      expect(rows.map { |row| row[:id] }).to eq(ids(second, first))
      expect(rows).to all(include(billed: true, invoice_number: 'RE-1', billing_id: group_id))
      expect(rows.first).to include(:tags, :start_time, :end_time, :duration_minutes)
    end

    it 'takes the given name, trims the invoice number and defaults billed_on to today' do
      travel_to(Time.zone.parse('2026-12-17 10:00')) do
        bill(invoice_number: "  RE-7 \n", name: '  Dezember  ', time_session_ids: ids(first))
      end

      group = in_org { TimeSessionGroup.find_by!(invoice_number: 'RE-7') }
      expect(group.name).to eq('Dezember')
      expect(group.billed_at.to_date).to eq(Date.new(2026, 12, 17))
    end

    it 'records the creation activity of the web bulk assign, by the actor' do
      bill(invoice_number: 'RE-ACT', time_session_ids: ids(first))

      group = in_org { TimeSessionGroup.find_by!(invoice_number: 'RE-ACT') }
      activities = in_org { group.activities.pluck(:action, :actor_id) }
      expect(activities).to include(['created', admin.id])
      expect(activities.map(&:last).uniq).to eq([admin.id])
    end
  end

  describe 'an unbilled Abrechnung of the invoice number' do
    let!(:held) { create_plus_time_session(project: project, creator: colleague, duration: 15) }
    let!(:group) { create_group(name: 'November', invoice_number: 'RE-2') }

    before { put_in_group(group, held) }

    it 'assigns the entries, bills it and names the entries it already held (assigned_and_billed)' do
      outcome = bill(invoice_number: 'RE-2', time_session_ids: ids(first, second))

      expect(outcome.payload[:action]).to eq('assigned_and_billed')
      expect(outcome.payload[:other_session_ids]).to eq([held.id])
      expect(outcome.payload[:billing]).to include(id: group.id, name: 'November', billed: true,
                                                   time_session_count: 3, total_minutes: 105)
      expect(group_count).to eq(1)
      expect(billing_state(first, second, held).values.map { |state| state.values_at(:billed, :invoice) })
        .to all(eq([true, 'RE-2']))
    end

    it 'records the same activities as the web billing an Abrechnung through the same actor' do
      web_group = create_group(name: 'Web', invoice_number: nil)
      web_session = create_plus_time_session(project: project, creator: colleague)
      put_in_group(web_group, web_session)
      expected = web_billing_activities(web_group, 'WEB-1')

      bill(invoice_number: 'RE-2', time_session_ids: ids(first))

      expect(in_org { group.activities.pluck(:action) }).to match_array(expected)
      expect(in_org { group.activities.distinct.pluck(:actor_id) }).to all(eq(admin.id))
    end

    it 'ignores the name for an existing Abrechnung' do
      bill(invoice_number: 'RE-2', name: 'Anders', time_session_ids: ids(first))

      expect(in_org { group.reload.name }).to eq('November')
    end
  end

  describe 'a billed Abrechnung of the invoice number' do
    let!(:group) { create_group(name: 'RE-3') }

    before do
      put_in_group(group, first, second)
      bill_group(group, 'RE-3')
    end

    it 'answers already_billed and writes nothing when it holds every entry (idempotent re-run)' do
      before = in_org { [group.reload.updated_at, TimeSession.where(id: ids(first, second)).pluck(:updated_at)] }
      activity_count = in_org { Activity.count }

      outcome = bill(invoice_number: 'RE-3', time_session_ids: ids(first, second))

      expect(outcome.payload[:action]).to eq('already_billed')
      expect(outcome.payload[:billing]).to include(id: group.id, billed: true, time_session_count: 2)
      expect(in_org { [group.reload.updated_at, TimeSession.where(id: ids(first, second)).pluck(:updated_at)] })
        .to eq(before)
      expect(in_org { Activity.count }).to eq(activity_count)
    end

    it 'answers already_billed for a subset of what it holds' do
      expect(bill(invoice_number: 'RE-3', time_session_ids: ids(first)).payload[:action]).to eq('already_billed')
    end

    it 'refuses invoice_already_billed when an entry is not in it, and writes nothing' do
      third = create_plus_time_session(project: project, creator: colleague)

      outcome = bill(invoice_number: 'RE-3', time_session_ids: ids(first, third))

      expect(outcome.refusal).to eq(:invoice_already_billed)
      expect(in_org { third.reload }).to have_attributes(billed: false, time_session_group_id: nil)
    end
  end

  describe 'the entry guards' do
    it 'refuses sessions_billed for an entry billed under another invoice, all or nothing' do
      other = create_group(name: 'Alt')
      put_in_group(other, second)
      bill_group(other, 'RE-OLD')

      outcome = bill(invoice_number: 'RE-NEW', time_session_ids: ids(first, second))

      expect(outcome.refusal).to eq(:sessions_billed)
      expect(outcome.affected).to eq(1)
      expect(outcome.message).to include('1')
      expect(outcome.message).not_to include('RE-NEW')
      expect(group_count).to eq(1)
      expect(billing_state(first)[first.id]).to include(billed: false, group_id: nil)
    end

    it 'refuses sessions_billed for an entry billed by itself' do
      in_org { TimeSession.where(id: second.id).update_all(billed: true, invoice_number: 'RE-X') }

      expect(bill(invoice_number: 'RE-NEW', time_session_ids: ids(first, second)).refusal).to eq(:sessions_billed)
    end

    context 'with an entry in another unbilled Abrechnung' do
      let!(:other) { create_group(name: 'Offen') }

      before { put_in_group(other, second) }

      it 'refuses sessions_in_other_group and writes nothing' do
        outcome = bill(invoice_number: 'RE-4', time_session_ids: ids(first, second))

        expect(outcome.refusal).to eq(:sessions_in_other_group)
        expect(outcome.affected).to eq(1)
        expect(group_count).to eq(1)
        expect(in_org { second.reload.time_session_group_id }).to eq(other.id)
      end

      it 'moves it with move_from_other_groups: true, as the web bulk assign does' do
        outcome = bill(invoice_number: 'RE-4', time_session_ids: ids(first, second), move_from_other_groups: true)

        expect(outcome.payload[:action]).to eq('created_and_billed')
        new_id = outcome.payload.dig(:billing, :id)
        expect(billing_state(second)[second.id]).to include(group_id: new_id, billed: true)
        expect(in_org { TimeSession.where(time_session_group_id: other.id).count }).to eq(0)
      end
    end
  end

  describe 'dry_run' do
    it 'answers would_create_and_bill with the billing the write would leave, writing nothing' do
      outcome = bill(invoice_number: 'RE-5', time_session_ids: ids(first, second), dry_run: true,
                     billed_on: '2026-12-01')

      expect(outcome.payload[:action]).to eq('would_create_and_bill')
      expect(outcome.payload[:dry_run]).to be(true)
      expect(outcome.payload[:billing]).to eq(
        id: nil, name: 'RE-5', invoice_number: 'RE-5', billed: true, billed_at: '2026-12-01',
        time_session_count: 2, total_minutes: 90
      )
      expect(outcome.payload[:time_sessions]).to all(include(billed: false, billing_id: nil))
      expect(group_count).to eq(0)
    end

    it 'answers would_assign_and_bill with the entries the Abrechnung already holds, writing nothing' do
      held = create_plus_time_session(project: project, creator: colleague, duration: 45)
      group = create_group(name: 'Offen', invoice_number: 'RE-6')
      put_in_group(group, held)

      outcome = bill(invoice_number: 'RE-6', time_session_ids: ids(first), dry_run: true)

      expect(outcome.payload).to include(action: 'would_assign_and_bill', other_session_ids: [held.id])
      expect(outcome.payload[:billing]).to include(id: group.id, time_session_count: 2, total_minutes: 105)
      expect(in_org { group.reload.billed? }).to be(false)
      expect(in_org { first.reload.time_session_group_id }).to be_nil
    end

    it 'still refuses what the write would refuse' do
      group = create_group(name: 'RE-8')
      put_in_group(group, first)
      bill_group(group, 'RE-8')

      expect(bill(invoice_number: 'RE-8', time_session_ids: ids(second), dry_run: true).refusal)
        .to eq(:invoice_already_billed)
    end
  end

  describe 'all or nothing' do
    it 'rolls the new Abrechnung back when the assign guard fires at write time' do
      allow(TimeSessionGroupAssigner).to receive(:call)
        .and_raise(Actors::ActorError.new('billed meanwhile', code: :sessions_billed))

      outcome = bill(invoice_number: 'RE-9', time_session_ids: ids(first, second))

      expect(outcome.refusal).to eq(:concurrent_change)
      expect(group_count).to eq(0)
    end

    it 'rolls the assignment back when billing fails after it' do
      failure = Actors::BaseActor::Result.new(success: false, errors: ['taken'], code: :validation_failed)
      allow(Actors::UpdateTimeSessionGroupBilling).to receive(:call).and_return(failure)

      outcome = bill(invoice_number: 'RE-10', time_session_ids: ids(first, second))

      expect(outcome.refusal).to eq(:concurrent_change)
      expect(group_count).to eq(0)
      expect(in_org { TimeSession.where(id: ids(first, second)).pluck(:time_session_group_id) }).to eq([nil, nil])
    end

    it 'maps a production RecordNotUnique (:internal_error) to concurrent_change when another writer took the invoice number' do
      create_group(name: 'Racer', invoice_number: 'RE-RACE')
      allow_any_instance_of(described_class).to receive(:load_group).and_return(nil)
      allow(Rails.application.config.x.actors).to receive(:reraise_unexpected).and_return(false)
      allow(TimeSessionGroupBillingService).to receive(:mark_as_billed)
        .and_raise(ActiveRecord::RecordNotUnique, 'duplicate key')

      outcome = bill(invoice_number: 'RE-RACE', time_session_ids: ids(first))

      expect(outcome.refusal).to eq(:concurrent_change)
      expect(in_org { TimeSessionGroup.where(invoice_number: 'RE-RACE').count }).to eq(1)
      expect(in_org { first.reload.time_session_group_id }).to be_nil
    end

    it 'keeps internal_error when UpdateTimeSessionGroupBilling fails without an invoice number conflict' do
      failure = Actors::BaseActor::Result.new(success: false, errors: ['db hiccup'], code: :internal_error)
      allow(Actors::UpdateTimeSessionGroupBilling).to receive(:call).and_return(failure)

      outcome = bill(invoice_number: 'RE-ERR', time_session_ids: ids(first))

      expect(outcome.refusal).to eq(:internal_error)
      expect(group_count).to eq(0)
    end

    it 'locks the group and requested sessions in canonical id order on writes, and not on dry_run' do
      queries = []
      callback = ->(_name, _start, _finish, _id, payload) { queries << payload[:sql] }

      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
        bill(invoice_number: 'RE-LOCK', time_session_ids: ids(second, first))
      end

      expect(queries).to include(a_string_matching(/FROM "time_session_groups".*FOR UPDATE/m))
      expect(queries).to include(a_string_matching(/FROM "time_sessions".*ORDER BY "time_sessions"\."id" ASC FOR UPDATE/m))

      queries.clear
      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') do
        bill(invoice_number: 'RE-LOCK-DRY', time_session_ids: ids(second, first), dry_run: true)
      end

      expect(queries).not_to include(a_string_matching(/FOR UPDATE/))
    end

    it 'returns concurrent_change instead of raising KeyError when a session disappears before rows_for' do
      allow_any_instance_of(described_class).to receive(:decide_and_write).and_wrap_original do |original, *args|
        result = original.call(*args)
        in_org { first.update_column(:deleted_at, Time.current) }
        result
      end

      outcome = bill(invoice_number: 'RE-GONE', time_session_ids: ids(first), dry_run: true)

      expect(outcome.refusal).to eq(:concurrent_change)
    end
  end

  describe 'rights' do
    let(:finance) do
      user = create(:user)
      in_org do
        role = create(:role, organisation: organisation, title: 'Finance')
        create(:membership, user: user, organisation: organisation, role: role, active: true)
      end
      create_plus_time_permission(user: user, project: project, can_view_all: true)
      user
    end
    let(:finance_token) { create_plus_token(user: finance, organisation: organisation, read_only: false) }

    it 'lets a Finance user bill their own entries' do
      own = create_plus_time_session(project: project, creator: finance)

      outcome = bill(actor: finance, token: finance_token, invoice_number: 'RE-F', time_session_ids: ids(own))

      expect(outcome.payload[:action]).to eq('created_and_billed')
    end

    it 'refuses a Finance user who is not an admin entries of other people, writing nothing' do
      own = create_plus_time_session(project: project, creator: finance)

      expect do
        bill(actor: finance, token: finance_token, invoice_number: 'RE-F', time_session_ids: ids(own, first))
      end.to raise_error(Pundit::NotAuthorizedError)
      expect(group_count).to eq(0)
    end

    it 'refuses a Finance user when an existing unbilled Abrechnung already holds another person\'s entry' do
      own = create_plus_time_session(project: project, creator: finance)
      group = create_group(name: 'Gemischt', invoice_number: 'RE-F-MIX')
      put_in_group(group, first)

      expect do
        bill(actor: finance, token: finance_token, invoice_number: 'RE-F-MIX', time_session_ids: ids(own))
      end.to raise_error(Pundit::NotAuthorizedError)

      expect(in_org { group.reload.billed? }).to be(false)
      expect(billing_state(first, own).values).to all(include(billed: false))
    end

    it 'refuses a Finance user on dry_run when an existing unbilled Abrechnung holds another person\'s entry' do
      own = create_plus_time_session(project: project, creator: finance)
      group = create_group(name: 'Gemischt', invoice_number: 'RE-F-MIX-DRY')
      put_in_group(group, first)

      expect do
        bill(actor: finance, token: finance_token, invoice_number: 'RE-F-MIX-DRY',
             time_session_ids: ids(own), dry_run: true)
      end.to raise_error(Pundit::NotAuthorizedError)
    end

    it 'scopes already_billed totals to what a non-admin Finance user can see' do
      viewer = create_plus_actor(organisation: organisation)
      create_plus_time_permission(user: viewer, project: project) # own entries only
      in_org do
        role = create(:role, organisation: organisation, title: 'Buchhaltung')
        Membership.find_by!(user: viewer, organisation: organisation).update!(role: role)
      end
      viewer_token = create_plus_token(user: viewer, organisation: organisation, read_only: false)
      own = create_plus_time_session(project: project, creator: viewer, duration: 25)
      group = create_group(name: 'RE-F-DONE')
      put_in_group(group, own, first)
      bill_group(group, 'RE-F-DONE')

      outcome = bill(actor: viewer, token: viewer_token, invoice_number: 'RE-F-DONE', time_session_ids: ids(own))

      expect(outcome).to be_success
      expect(outcome.payload[:action]).to eq('already_billed')
      expect(outcome.payload[:billing]).to include(time_session_count: 1, total_minutes: 25)
    end

    it 'refuses a plain member, even for their own entries' do
      create_plus_time_permission(user: colleague, project: project)
      token = create_plus_token(user: colleague, organisation: organisation, read_only: false)

      expect do
        bill(actor: colleague, token: token, invoice_number: 'RE-M', time_session_ids: ids(first))
      end.to raise_error(Pundit::NotAuthorizedError)
      expect(group_count).to eq(0)
    end

    it 'refuses a plain member on a dry run too' do
      create_plus_time_permission(user: colleague, project: project)
      token = create_plus_token(user: colleague, organisation: organisation, read_only: false)

      expect do
        bill(actor: colleague, token: token, invoice_number: 'RE-M', time_session_ids: ids(first), dry_run: true)
      end.to raise_error(Pundit::NotAuthorizedError)
    end

    it 'answers sessions_not_found for an entry the actor cannot see' do
      viewer = create_plus_actor(organisation: organisation)
      create_plus_time_permission(user: viewer, project: project) # own entries only
      in_org do
        role = create(:role, organisation: organisation, title: 'Buchhaltung')
        Membership.find_by!(user: viewer, organisation: organisation).update!(role: role)
      end
      token = create_plus_token(user: viewer, organisation: organisation, read_only: false)

      outcome = bill(actor: viewer, token: token, invoice_number: 'RE-V', time_session_ids: ids(first))

      expect(outcome.refusal).to eq(:sessions_not_found)
      expect(outcome.affected).to eq(1)
    end
  end

  describe 'reach' do
    it 'answers sessions_not_found, counting only, for an entry of an organisation outside the token' do
      foreign = create_plus_time_session(project: create_plus_project(organisation: other_organisation),
                                         creator: create_plus_actor(organisation: other_organisation))

      outcome = bill(invoice_number: 'RE-R', time_session_ids: ids(first, foreign))

      expect(outcome.refusal).to eq(:sessions_not_found)
      expect(outcome.affected).to eq(1)
      expect(outcome.message).not_to include(foreign.id)
      expect(group_count).to eq(0)
    end

    it 'answers sessions_not_found for an entry outside a project-limited token' do
      other_project = create_plus_project(organisation: organisation)
      elsewhere = create_plus_time_session(project: other_project, creator: colleague)
      token = create_plus_project_token(user: admin, organisation: organisation, projects: [project])

      expect(bill(token: token, invoice_number: 'RE-R', time_session_ids: ids(first, elsewhere)).refusal)
        .to eq(:sessions_not_found)
    end

    it 'refuses group_outside_reach when an existing unbilled Abrechnung holds entries outside a project-limited token' do
      other_project = create_plus_project(organisation: organisation)
      elsewhere = create_plus_time_session(project: other_project, creator: colleague, duration: 45)
      group = create_group(name: 'Cross-Project', invoice_number: 'RE-SCOPE')
      put_in_group(group, elsewhere)
      token = create_plus_project_token(user: admin, organisation: organisation, projects: [project])

      outcome = bill(token: token, invoice_number: 'RE-SCOPE', time_session_ids: ids(first))

      expect(outcome.refusal).to eq(:group_outside_reach)
      expect(outcome.message).not_to include(elsewhere.id)
      expect(in_org { group.reload.billed? }).to be(false)
      expect(billing_state(first, elsewhere).values).to all(include(billed: false))
    end

    it 'refuses group_outside_reach on dry_run when an existing unbilled Abrechnung holds entries outside reach' do
      other_project = create_plus_project(organisation: organisation)
      elsewhere = create_plus_time_session(project: other_project, creator: colleague, duration: 45)
      group = create_group(name: 'Cross-Project', invoice_number: 'RE-SCOPE-DRY')
      put_in_group(group, elsewhere)
      token = create_plus_project_token(user: admin, organisation: organisation, projects: [project])

      outcome = bill(token: token, invoice_number: 'RE-SCOPE-DRY', time_session_ids: ids(first), dry_run: true)

      expect(outcome.refusal).to eq(:group_outside_reach)
      expect(outcome.message).not_to include(elsewhere.id)
    end

    it 'scopes already_billed totals to the token project reach' do
      other_project = create_plus_project(organisation: organisation)
      elsewhere = create_plus_time_session(project: other_project, creator: colleague, duration: 45)
      group = create_group(name: 'Cross-Project-Billed')
      put_in_group(group, first, elsewhere)
      bill_group(group, 'RE-SCOPE-DONE')
      token = create_plus_project_token(user: admin, organisation: organisation, projects: [project])

      outcome = bill(token: token, invoice_number: 'RE-SCOPE-DONE', time_session_ids: ids(first))

      expect(outcome).to be_success
      expect(outcome.payload[:action]).to eq('already_billed')
      expect(outcome.payload[:billing]).to include(time_session_count: 1, total_minutes: 60)
    end

    it 'answers sessions_not_found for a soft-deleted entry and an unknown id' do
      in_org { second.update_column(:deleted_at, Time.current) }

      outcome = bill(invoice_number: 'RE-R', time_session_ids: [first.id, second.id, SecureRandom.uuid])

      expect(outcome.refusal).to eq(:sessions_not_found)
      expect(outcome.affected).to eq(2)
    end

    it 'refuses mixed_organisations for entries of two organisations in reach' do
      ActsAsTenant.with_tenant(other_organisation) do
        create(:membership, user: admin, organisation: other_organisation,
                            role: Role.find_or_create_account_admin(other_organisation), active: true)
      end
      foreign = create_plus_time_session(project: create_plus_project(organisation: other_organisation),
                                         creator: admin)
      pat = build(:personal_access_token, user: admin, organisations: [organisation, other_organisation],
                                          read_only: false)
      pat.token_hash = nil
      pat.token_prefix = nil
      pat.generate_token!

      expect(bill(token: pat, invoice_number: 'RE-R', time_session_ids: ids(first, foreign)).refusal)
        .to eq(:mixed_organisations)
    end
  end

  describe 'input' do
    {
      'a blank invoice number' => { invoice_number: '   ' },
      'an invoice number with a space inside' => { invoice_number: 'RE 2026' },
      'an invoice number with a no-break space inside' => { invoice_number: "RE\u00A02026" },
      'an invoice number of 65 characters' => { invoice_number: 'R' * 65 },
      'an invoice number that is not text' => { invoice_number: 2026 }
    }.each do |label, input|
      it "refuses invalid_invoice_number for #{label}" do
        expect(bill(time_session_ids: ids(first), **input).refusal).to eq(:invalid_invoice_number)
      end
    end

    it 'accepts an invoice number of 64 characters' do
      expect(bill(invoice_number: 'R' * 64, time_session_ids: ids(first))).to be_success
    end

    {
      'no list' => 'abc',
      'an empty list' => [],
      'a malformed id' => ['not-a-uuid'],
      'a list of more than 500' => Array.new(501) { SecureRandom.uuid },
      'a list with a non-string' => [{ 'id' => 'x' }]
    }.each do |label, value|
      it "refuses invalid_time_session_ids for #{label}" do
        expect(bill(invoice_number: 'RE-1', time_session_ids: value).refusal).to eq(:invalid_time_session_ids)
      end
    end

    it 'refuses invalid_time_session_ids for a repeated id or invalid UTF-8' do
      expect(bill(invoice_number: 'RE-1', time_session_ids: [first.id, first.id.upcase]).refusal)
        .to eq(:invalid_time_session_ids)
      expect(bill(invoice_number: 'RE-1', time_session_ids: ["\xFF".dup.force_encoding('UTF-8')]).refusal)
        .to eq(:invalid_time_session_ids)
    end

    it 'refuses invalid_billed_on for an unreadable, impossible, year-zero or invalid-UTF-8 date' do
      ['17.12.2026', '2026-02-30', '99999-01-01', '0000-01-01', "\xFF".dup.force_encoding('UTF-8')].each do |value|
        expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), billed_on: value).refusal)
          .to eq(:invalid_billed_on), value.inspect
      end
    end

    it 'refuses invalid_name for a name over 255 characters or containing control characters' do
      expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), name: 'n' * 256).refusal)
        .to eq(:invalid_name)
      expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), name: "Dezember\u00001").refusal)
        .to eq(:invalid_name)
      expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), name: "Dezember\n1").refusal)
        .to eq(:invalid_name)
    end

    it 'refuses invalid_flag for a flag that is not true or false' do
      expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), dry_run: 'yes').refusal).to eq(:invalid_flag)
      expect(bill(invoice_number: 'RE-1', time_session_ids: ids(first), move_from_other_groups: 1).refusal)
        .to eq(:invalid_flag)
    end

    it 'has a text in both languages for every refusal, none repeating a caller value' do
      described_class::REFUSALS.each do |refusal|
        %i[de en].each do |locale|
          text = I18n.with_locale(locale) { described_class.refusal_text(refusal, count: 2) }
          expect(text).not_to match(/translation missing/i), "#{locale}.#{refusal}"
          expect(text).not_to include('%{')
        end
      end
    end
  end
end
