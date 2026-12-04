# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe Zeitenplus::Worklog::Query do
  include ActiveSupport::Testing::TimeHelpers

  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:other_project) { create_plus_project(organisation: organisation) }
  let(:today) { Date.new(2026, 12, 3) } # Thursday in 2026-11-30..2026-12-06 week

  before do
    ActsAsTenant.current_tenant = organisation
    create_plus_time_permission(user: user, project: project, can_view_all: true)
    create_plus_time_permission(user: user, project: other_project, can_view_all: true)
  end

  after { ActsAsTenant.current_tenant = nil }

  def book(date:, duration: 60, project: self.project, ticket: nil, meeting: nil, billed: false,
           start_time: nil, end_time: nil, created_at: nil)
    session = create_plus_time_session(
      project: project,
      creator: user,
      duration: duration,
      occurred_on: date.in_time_zone.beginning_of_day,
      ticket: ticket,
      meeting: meeting,
      billed: billed
    )
    session.update_column(:created_at, created_at) if created_at
    return session unless start_time && end_time

    Zeitenplus::TimeSessions::SpanWrite.call(time_session: session, start_time: start_time, end_time: end_time)
    session
  end

  def base_scope
    TimeSession.where(organisation_id: organisation.id, creator_id: user.id)
  end

  def call_query(params: {}, target_user: user, target_today: today, scope: base_scope)
    described_class.call(
      scope: scope,
      user: target_user,
      organisation: organisation,
      params: params,
      today: target_today
    )
  end

  describe 'parameter normalization and defaults' do
    it 'defaults to calendar workweek descending anchored on today' do
      result = call_query

      expect(result.view).to eq('calendar')
      expect(result.range).to eq('workweek')
      expect(result.anchor_date).to eq(today)
      expect(result.today).to eq(today)
      expect(result.default_sort).to eq('desc')
      expect(result.sort).to eq('desc')
      expect(result.days).to eq((Date.new(2026, 11, 30)..Date.new(2026, 12, 4)).to_a)
      expect(result.range_start).to eq(Date.new(2026, 11, 30))
      expect(result.range_end).to eq(Date.new(2026, 12, 4))
    end

    it 'normalizes workweek to week in list view and defaults range to week' do
      list_default = call_query(params: { 'view' => 'list' })
      list_workweek = call_query(params: { view: 'list', range: 'workweek' })

      [list_default, list_workweek].each do |result|
        expect(result.view).to eq('list')
        expect(result.range).to eq('week')
        expect(result.days).to eq((Date.new(2026, 11, 30)..Date.new(2026, 12, 6)).to_a)
        expect(result.default_sort).to eq('desc')
      end
    end

    it 'uses ascending default sort when range is day and accepts ActionController::Parameters' do
      raw_params = ActionController::Parameters.new(view: 'calendar', range: 'day', date: '2026-12-01')
      result = call_query(params: raw_params)

      expect(result.range).to eq('day')
      expect(result.anchor_date).to eq(Date.new(2026, 12, 1))
      expect(result.days).to eq([Date.new(2026, 12, 1)])
      expect(result.default_sort).to eq('asc')
      expect(result.sort).to eq('asc')
    end

    [
      { view: 'bogus', range: 'bogus', sort: 'bogus', date: 'not-a-date' },
      { date: ['2026-12-01'] },
      { date: { value: '2026-12-01' } },
      { date: '99999-01-01' },
      { date: 20_261_201 }
    ].each do |bad_params|
      it "falls back safely for #{bad_params.inspect}" do
        result = call_query(params: bad_params)
        expect(result.view).to eq('calendar')
        expect(result.range).to eq('workweek')
        expect(result.anchor_date).to eq(today)
        expect(result.sort).to eq('desc')
      end
    end

    it 'defaults today to user.time_zone.today when today is omitted' do
      honolulu_user = create(:user, timezone: 'Pacific/Honolulu')
      travel_to(Time.utc(2026, 12, 4, 2, 0)) do
        result = call_query(target_user: honolulu_user, target_today: nil)

        expect(result.today).to eq(Date.new(2026, 12, 3))
        expect(result.anchor_date).to eq(Date.new(2026, 12, 3))
      end
    end
  end

  describe 'sorting, day ordering and weekend_minutes' do
    let(:monday) { Date.new(2026, 11, 30) }
    let(:tuesday) { Date.new(2026, 12, 1) }

    it 'orders scheduled entries asc or desc with unscheduled entries always last in each day' do
      base_time = Time.zone.local(2026, 11, 30, 8, 0)
      unscheduled_old = book(date: monday, duration: 20, created_at: base_time)
      unscheduled_new = book(date: monday, duration: 25, created_at: base_time + 1.minute)
      early = book(date: monday, duration: 60, start_time: '09:00', end_time: '10:00', created_at: base_time + 2.minutes)
      late = book(date: monday, duration: 60, start_time: '14:00', end_time: '15:00', created_at: base_time + 3.minutes)
      same_start_longer = book(date: monday, duration: 90, start_time: '09:00', end_time: '10:30', created_at: base_time + 4.minutes)

      asc_result = call_query(params: { view: 'calendar', range: 'workweek', sort: 'asc' })
      expect(asc_result.entries_by_day[monday].map { |entry| entry.session.id })
        .to eq([early.id, same_start_longer.id, late.id, unscheduled_old.id, unscheduled_new.id])

      desc_result = call_query(params: { view: 'calendar', range: 'workweek', sort: 'desc' })
      expect(desc_result.entries_by_day[monday].map { |entry| entry.session.id })
        .to eq([late.id, same_start_longer.id, early.id, unscheduled_new.id, unscheduled_old.id])
    end

    it 'reverses day keys only for list week descending while keeping every visible day present' do
      book(date: monday, duration: 30)
      book(date: tuesday, duration: 45)

      list_desc = call_query(params: { view: 'list', range: 'week', sort: 'desc' })
      expect(list_desc.entries_by_day.keys).to eq((Date.new(2026, 11, 30)..Date.new(2026, 12, 6)).to_a.reverse)
      expect(list_desc.entries.map(&:date)).to eq([tuesday, monday])

      calendar_desc = call_query(params: { view: 'calendar', range: 'week', sort: 'desc' })
      expect(calendar_desc.entries_by_day.keys).to eq((Date.new(2026, 11, 30)..Date.new(2026, 12, 6)).to_a)
      expect(calendar_desc.entries.map(&:date)).to eq([monday, tuesday])
    end

    it 'computes weekend_minutes for calendar workweek using Saturday and Sunday only' do
      book(date: Date.new(2026, 12, 4), duration: 60) # Friday (visible)
      book(date: Date.new(2026, 12, 5), duration: 40) # Saturday
      book(date: Date.new(2026, 12, 6), duration: 35) # Sunday
      book(date: Date.new(2026, 12, 7), duration: 99) # Next Monday (must NOT be counted)

      workweek_cal = call_query(params: { view: 'calendar', range: 'workweek' })
      expect(workweek_cal.weekend_minutes).to eq(75)
      expect(workweek_cal.total_minutes).to eq(60)
      expect(workweek_cal.day_totals[Date.new(2026, 12, 4)]).to eq(60)
    end

    [
      { view: 'calendar', range: 'week' },
      { view: 'calendar', range: 'day' },
      { view: 'list', range: 'week' }
    ].each do |non_workweek_params|
      it "returns 0 weekend_minutes for #{non_workweek_params.inspect}" do
        book(date: Date.new(2026, 12, 5), duration: 40)

        expect(call_query(params: non_workweek_params).weekend_minutes).to eq(0)
      end
    end
  end

  describe 'spans, deterministic tags, subject permissions and query count' do
    let(:ticket) { create_plus_ticket(project: project, creator: user) }
    let(:meeting) { create(:meeting, project: project, organisation: organisation, creator: user) }
    let(:forbidden_ticket) { create_plus_ticket(project: other_project, creator: user) }

    it 'extracts span fields, deterministic tags and billed state' do
      session = book(date: today, duration: 90, ticket: ticket, billed: true,
                     start_time: '09:15', end_time: '10:45')
      unspanned = book(date: today - 1, duration: 30, billed: false)

      tag_b = create(:tag, organisation: organisation, name: 'beta')
      tag_a = create(:tag, organisation: organisation, name: 'alpha')
      tag_c = create(:tag, organisation: organisation, name: 'gamma')

      base_tag_time = Time.zone.local(2026, 12, 1, 10, 0)
      create(:tagging, tag: tag_b, taggable: session, created_at: base_tag_time)
      create(:tagging, tag: tag_a, taggable: session, created_at: base_tag_time)
      create(:tagging, tag: tag_c, taggable: session, created_at: base_tag_time + 1.minute)

      result = call_query
      entry = result.entries.find { |item| item.session.id == session.id }
      plain_entry = result.entries.find { |item| item.session.id == unspanned.id }

      expect(entry.start_time).to eq('09:15')
      expect(entry.end_time).to eq('10:45')
      expect(entry.start_minutes).to eq((9 * 60) + 15)
      expect(entry.end_minutes).to eq((10 * 60) + 45)
      expect(entry.billed).to be(true)
      expect(entry.first_tag).to eq(tag_a)
      expect(entry.extra_tags_count).to eq(2)
      expect(entry.all_tags).to eq([tag_a, tag_b, tag_c])

      expect(plain_entry.start_time).to be_nil
      expect(plain_entry.end_time).to be_nil
      expect(plain_entry.start_minutes).to be_nil
      expect(plain_entry.end_minutes).to be_nil
      expect(plain_entry.billed).to be(false)
      expect(plain_entry.first_tag).to be_nil
      expect(plain_entry.extra_tags_count).to eq(0)
      expect(plain_entry.all_tags).to eq([])
    end

    it 'batch-checks role permissions and respects explicit no_access and archived projects' do
      role = create(:role, organisation: organisation)
      create(:project_read_permission, role: role, area: 'tickets')
      role_user = create(:user)
      create(:membership, user: role_user, organisation: organisation, role: role, active: true)
      create(:project_permission, user: role_user, project: other_project, tickets_access: :no_access)

      archived_project = create_plus_project(organisation: organisation, archived_at: Time.current)
      archived_ticket = create_plus_ticket(project: archived_project, creator: role_user)

      ticket_entry_session = create_plus_time_session(
        project: project, creator: role_user, ticket: ticket, occurred_on: today.in_time_zone.beginning_of_day
      )
      meeting_entry_session = create_plus_time_session(
        project: project, creator: role_user, meeting: meeting, occurred_on: today.in_time_zone.beginning_of_day
      )
      denied_ticket_session = create_plus_time_session(
        project: other_project, creator: role_user, ticket: forbidden_ticket, occurred_on: today.in_time_zone.beginning_of_day
      )
      archived_ticket_session = create_plus_time_session(
        project: archived_project, creator: role_user, ticket: archived_ticket, occurred_on: today.in_time_zone.beginning_of_day
      )
      subjectless_session = create_plus_time_session(
        project: project, creator: role_user, occurred_on: today.in_time_zone.beginning_of_day
      )

      role_scope = TimeSession.where(organisation_id: organisation.id, creator_id: role_user.id)
      result = call_query(target_user: role_user, scope: role_scope)
      by_id = result.entries.index_by { |entry| entry.session.id }

      expect(by_id[ticket_entry_session.id].subject_linkable).to be(true)
      expect(by_id[meeting_entry_session.id].subject_linkable).to be(false)
      expect(by_id[denied_ticket_session.id].subject_linkable).to be(false)
      expect(by_id[archived_ticket_session.id].subject_linkable).to be(false)
      expect(by_id[subjectless_session.id].subject_linkable).to be(false)
    end

    it 'grants meeting subject_linkable from local per-project permission' do
      ProjectPermission.find_by!(user: user, project: project).update!(meetings_access: :read_only)
      local_meeting_session = book(date: today, meeting: meeting)

      result = call_query
      local_entry = result.entries.find { |entry| entry.session.id == local_meeting_session.id }

      expect(local_entry.subject_linkable).to be(true)
    end

    it 'allows admins to link tickets and meetings including archived projects without Prosopite alerts' do
      admin = create_plus_admin(organisation: organisation)
      archived_project = create_plus_project(organisation: organisation, archived_at: Time.current)
      archived_ticket = create_plus_ticket(project: archived_project, creator: admin)

      admin_ticket_session = create_plus_time_session(
        project: archived_project, creator: admin, ticket: archived_ticket, occurred_on: today.in_time_zone.beginning_of_day
      )
      admin_meeting_session = create_plus_time_session(
        project: project, creator: admin, meeting: meeting, occurred_on: today.in_time_zone.beginning_of_day
      )
      admin_scope = TimeSession.where(organisation_id: organisation.id, creator_id: admin.id)

      admin_result = call_query(target_user: admin, scope: admin_scope)
      admin_by_id = admin_result.entries.index_by { |entry| entry.session.id }

      expect(admin_by_id[admin_ticket_session.id].subject_linkable).to be(true)
      expect(admin_by_id[admin_meeting_session.id].subject_linkable).to be(true)
    end

    it 'wires in-memory project and organisation associations so presentation reads trigger zero queries' do
      book(date: today, ticket: ticket)
      book(date: today - 1, meeting: meeting)

      result = call_query

      queries = capture_sql do
        result.entries.each do |entry|
          entry.project.organisation
          next unless entry.subject

          entry.subject.project.organisation
        end
      end

      expect(queries).to be_empty
    end

    it 'handles TimeSession.none cleanly with empty entries and zero totals' do
      result = call_query(scope: TimeSession.none)

      expect(result.entries).to be_empty
      expect(result.total_minutes).to eq(0)
      expect(result.weekend_minutes).to eq(0)
      expect(result.day_totals.values).to all(eq(0))
    end
  end
end
