# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe 'Zeiten+ personal worklog', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:organisation) { create(:organisation) }
  let(:admin_role) { create(:admin_role, organisation: organisation) }
  let(:member_role) { create(:role, organisation: organisation) }
  let(:user) { create(:user, timezone: 'Europe/Berlin', language_preference: 'de') }
  let(:colleague) { create(:user, timezone: 'Europe/Berlin') }

  let(:today) { Date.new(2026, 12, 9) } # Wednesday

  around do |example|
    travel_to(Time.find_zone!('Europe/Berlin').local(2026, 12, 9, 11, 30, 0)) do
      example.run
    end
  end

  before do
    ActsAsTenant.current_tenant = organisation
    Prosopite.pause
  end

  after do
    Prosopite.resume
    ActsAsTenant.current_tenant = nil
  end

  def with_tenant(org = organisation, &block)
    ActsAsTenant.with_tenant(org, &block)
  end

  def join_org(person, role, org: organisation, active: true)
    with_tenant(org) do
      create(:membership, user: person, organisation: org, role: role, active: active)
    end
  end

  def create_project(name, org: organisation, archived: false)
    with_tenant(org) do
      create(:project, organisation: org, name: name, archived_at: (Time.current if archived))
    end
  end

  def grant_project_access(person, project, tickets: 'read_only', meetings: 'read_only', can_view_own: true, can_view_all: false)
    with_tenant(project.organisation) do
      perm = ProjectPermission.find_or_initialize_by(user: person, project: project)
      perm.skip_auto_subscribe = true
      perm.tickets_access = tickets
      perm.meetings_access = meetings
      perm.save!

      time_perm = TimeSessionPermission.find_or_initialize_by(user: person, project: project)
      time_perm.can_view_own = can_view_own
      time_perm.can_view_all = can_view_all
      time_perm.can_create_own = true
      time_perm.save!
    end
  end

  def book_session(project:, creator: user, date: today, duration: 60, start_time: nil, end_time: nil,
                   ticket: nil, meeting: nil, billed: false, time_session_group: nil,
                   description: 'Worklog entry', deleted_at: nil, created_at: nil)
    with_tenant(project.organisation) do
      occurred = Time.find_zone!('Europe/Berlin').local(date.year, date.month, date.day, 12, 0, 0)
      session = TimeSession.create!(
        organisation: project.organisation,
        project: project,
        creator: creator,
        occurred_on: occurred,
        duration: duration,
        description: description,
        ticket: ticket,
        meeting: meeting,
        billed: billed,
        billed_at: (Time.current if billed),
        time_session_group: time_session_group
      )
      if start_time && end_time
        Zeitenplus::TimeSessionSpan.create!(
          time_session_id: session.id,
          start_time: start_time,
          end_time: end_time
        )
      end

      session.update_columns(deleted_at: deleted_at) if deleted_at
      session.update_columns(created_at: created_at) if created_at

      session
    end
  end

  def attach_tag(session, name, created_at: Time.current)
    with_tenant(session.organisation) do
      tag = Tag.find_or_create_by!(organisation: session.organisation, name: name)
      tagging = Tagging.create!(tag: tag, taggable: session, user: session.creator)
      tagging.update_columns(created_at: created_at)
      tag
    end
  end

  def doc
    Nokogiri::HTML(response.body)
  end

  def worklog_path(**query)
    zeitenplus_organisation_worklog_path(organisation, query)
  end

  describe 'authentication, membership, and authorization' do
    it 'redirects unauthenticated visitors to sign in' do
      get worklog_path

      expect(response).to redirect_to(new_user_session_path)
    end

    it 'blocks access for a user who is not a member of the organisation' do
      other_org = create(:organisation)
      join_org(user, admin_role, org: organisation)
      sign_in user

      # Fresh session without current_organisation_id redirects to org selection
      get zeitenplus_organisation_worklog_path(other_org)
      expect(response).to redirect_to(select_organisation_path)

      # With an active session organisation, accessing a foreign org raises RecordNotFound (404)
      get worklog_path
      expect(response).to have_http_status(:ok)

      get zeitenplus_organisation_worklog_path(other_org)
      expect(response).to have_http_status(:not_found)
    end

    it 'redirects an inactive member to organisation selection' do
      join_org(user, admin_role, active: false)
      sign_in user

      get worklog_path

      expect(response).to redirect_to(select_organisation_path)
    end

    it 'redirects a member without any TimeSession viewing permission' do
      join_org(user, member_role)
      project = create_project('Restricted Project')
      grant_project_access(user, project, can_view_own: false, can_view_all: false)
      sign_in user

      get worklog_path

      expect(response).to redirect_to(organisation_root_path(organisation_id: organisation.id))
      expect(flash[:alert]).to eq(I18n.t('flash.time_sessions.no_overview_permission'))
    end
  end

  describe 'ViewingScope, personal ownership, and multi-organisation isolation' do
    it 'shows only current_user own non-deleted permitted sessions across billed and unbilled states' do
      join_org(user, member_role)
      join_org(colleague, member_role)

      permitted_project = create_project('Permitted Alpha')
      revoked_project = create_project('Revoked Beta')
      other_org = create(:organisation)
      other_admin = create(:admin_role, organisation: other_org)
      join_org(user, other_admin, org: other_org)
      other_project = create_project('Foreign Org Gamma', org: other_org)

      grant_project_access(user, permitted_project, can_view_own: true, can_view_all: true)
      grant_project_access(colleague, permitted_project, can_view_own: true)

      group = with_tenant { create(:time_session_group, organisation: organisation, creator: user) }

      unbilled_mine = book_session(
        project: permitted_project, creator: user, date: today, duration: 90,
        start_time: '09:00', end_time: '10:30', billed: false, description: 'Mine open'
      )
      billed_mine = book_session(
        project: permitted_project, creator: user, date: today, duration: 45,
        start_time: '11:00', end_time: '11:45', billed: true, time_session_group: group,
        description: 'Mine billed'
      )
      deleted_mine = book_session(
        project: permitted_project, creator: user, date: today, duration: 120,
        start_time: '13:00', end_time: '15:00', deleted_at: Time.current, description: 'Mine deleted'
      )
      colleague_entry = book_session(
        project: permitted_project, creator: colleague, date: today, duration: 180,
        start_time: '15:00', end_time: '18:00', description: 'Colleague entry'
      )
      revoked_entry = book_session(
        project: revoked_project, creator: user, date: today, duration: 240,
        start_time: '08:00', end_time: '12:00', description: 'Revoked project entry'
      )
      foreign_org_entry = book_session(
        project: other_project, creator: user, date: today, duration: 300,
        start_time: '08:00', end_time: '13:00', description: 'Other org entry'
      )

      sign_in user
      get worklog_path

      expect(response).to have_http_status(:ok)
      block_ids = doc.css('[data-zp-block]').map { |el| el['data-time-session-id'] }
      expect(block_ids).to contain_exactly(unbilled_mine.id, billed_mine.id)
      expect(block_ids).not_to include(deleted_mine.id, colleague_entry.id, revoked_entry.id, foreign_org_entry.id)

      expect(response.body).to include('Gesamt: 02:15')
      expect(doc.at_css("[data-time-session-id='#{unbilled_mine.id}']")['data-editable']).to eq('true')
      expect(doc.at_css("[data-time-session-id='#{billed_mine.id}']")['data-editable']).to eq('false')
    end
  end

  describe 'KPI strip and date anchoring' do
    it 'renders Today, This Week, and This Month KPIs anchored to real today even on another week' do
      join_org(user, admin_role)
      project = create_project('KPI Project')

      # Today: Dec 9 (Wed) = 120m (02:00)
      book_session(project: project, date: today, duration: 120, start_time: '09:00', end_time: '11:00')
      # Yesterday: Dec 8 (Tue) = 60m (01:00) -> Today delta +01:00 (+100%)
      book_session(project: project, date: today - 1, duration: 60, start_time: '09:00', end_time: '10:00')
      # Monday Dec 7 (this week) = 30m -> This week = 210m (03:30)
      book_session(project: project, date: Date.new(2026, 12, 7), duration: 30, start_time: '08:00', end_time: '08:30')
      # Previous week to date (Mon Nov 30 - Wed Dec 2): Nov 30 = 60m, Dec 1 = 90m -> prev week = 150m (02:30)
      book_session(project: project, date: Date.new(2026, 11, 30), duration: 60, start_time: '10:00', end_time: '11:00')
      book_session(project: project, date: Date.new(2026, 12, 1), duration: 90, start_time: '10:00', end_time: '11:30')
      # Previous month to date (Nov 1 - Nov 9): Nov 5 = 240m (04:00); this month to date = 300m (05:00).
      # Nov 15 and Nov 30 lie after Nov 9 and do not count.
      book_session(project: project, date: Date.new(2026, 11, 5), duration: 240, start_time: '09:00', end_time: '13:00')
      book_session(project: project, date: Date.new(2026, 11, 15), duration: 180, start_time: '09:00', end_time: '12:00')

      sign_in user
      get worklog_path(date: '2026-11-16')

      expect(response).to have_http_status(:ok)
      cards = doc.css('.zp-wl-kpi-card')
      expect(cards.size).to eq(3)

      expect(cards[0].at_css('.zp-wl-kpi-value').text.strip).to eq('02:00')
      expect(cards[0].text).to include('+01:00', '+100%', 'vs. Gestern: 01:00')

      expect(cards[1].at_css('.zp-wl-kpi-value').text.strip).to eq('03:30')
      expect(cards[1].text).to include('+01:00', '+40%', 'vs. Vorwoche (gleicher Zeitraum): 02:30')

      expect(cards[2].at_css('.zp-wl-kpi-value').text.strip).to eq('05:00')
      expect(cards[2].text).to include('+01:00', '+25%', 'vs. Vormonat (gleicher Zeitraum): 04:00')
    end

    it 'omits percentage when the previous baseline is 00:00' do
      join_org(user, admin_role)
      project = create_project('Zero Baseline')
      book_session(project: project, date: today, duration: 60, start_time: '09:00', end_time: '10:00')

      sign_in user
      get worklog_path

      expect(response).to have_http_status(:ok)
      today_card = doc.css('.zp-wl-kpi-card').first
      expect(today_card.at_css('.zp-wl-kpi-value').text.strip).to eq('01:00')
      expect(today_card.at_css('.zp-wl-kpi-pct')).to be_nil
      expect(today_card.text).to include('vs. Gestern: 00:00')
    end
  end

  describe 'calendar view' do
    it 'renders workweek (5 cols) by default, weekend hidden badge, overlaps, unscheduled lane, and deterministic first tag' do
      join_org(user, admin_role)
      project = create_project('Calendar Corp')
      ticket = with_tenant { create(:ticket, organisation: organisation, project: project, creator: user, title: 'Fix layout') }

      s_overlap_a = book_session(
        project: project, date: today, duration: 120, start_time: '09:00', end_time: '11:00', ticket: ticket
      )
      s_overlap_b = book_session(
        project: project, date: today, duration: 60, start_time: '10:00', end_time: '11:00', description: 'Second track'
      )
      s_adjacent = book_session(
        project: project, date: today, duration: 60, start_time: '11:00', end_time: '12:00', description: 'Back to back'
      )
      s_unscheduled = book_session(
        project: project, date: today, duration: 45, description: 'No span entry'
      )
      # Weekend hidden hours on Saturday Dec 12
      book_session(
        project: project, date: Date.new(2026, 12, 12), duration: 90, start_time: '10:00', end_time: '11:30'
      )

      attach_tag(s_overlap_a, 'zebra', created_at: Time.zone.now - 1.minute)
      attach_tag(s_overlap_a, 'alpha', created_at: Time.zone.now - 2.minutes)

      sign_in user
      get worklog_path

      expect(response).to have_http_status(:ok)
      expect(doc.css('.zp-wl-cal-day-head').size).to eq(5)
      expect(doc.at_css('.zp-wl-weekend-badge').text).to include('+01:30 am Wochenende')
      expect(response.body).to include('Gesamt: 04:45')

      # Deterministic first tag (earlier created_at wins over alphabetical 'alpha' vs 'zebra', or alphabetical on tie)
      block_a = doc.at_css(".zp-wl-block[data-time-session-id='#{s_overlap_a.id}']")
      block_b = doc.at_css(".zp-wl-block[data-time-session-id='#{s_overlap_b.id}']")
      block_adj = doc.at_css(".zp-wl-block[data-time-session-id='#{s_adjacent.id}']")

      expect(block_a['style']).to include('--zp-width: 50.0%;')
      expect(block_b['style']).to include('--zp-width: 50.0%;')
      expect(block_adj['style']).to include('--zp-width: 100.0%;')

      expect(block_a.at_css('.zp-wl-tag-chip').text).to include('alpha')
      expect(block_a.at_css('.zp-wl-tag-more').text.strip).to eq('+1')

      unscheduled_chip = doc.at_css(".zp-wl-unscheduled-chip[data-time-session-id='#{s_unscheduled.id}']")
      expect(unscheduled_chip).to be_present
      expect(unscheduled_chip.text).to include('00:45')
    end

    it 'supports day and week ranges and day-header drilldown links' do
      join_org(user, admin_role)
      project = create_project('Range Project')
      book_session(project: project, date: Date.new(2026, 12, 12), duration: 90, start_time: '10:00', end_time: '11:30')

      sign_in user
      get worklog_path(view: 'calendar', range: 'week')
      expect(response).to have_http_status(:ok)
      expect(doc.css('.zp-wl-cal-day-head').size).to eq(7)
      expect(response.body).to include('Gesamt: 01:30')

      day_link = doc.at_css('.zp-wl-cal-day-link')['href']
      expect(day_link).to include('range=day')
      get day_link
      expect(response).to have_http_status(:ok)
      expect(doc.css('.zp-wl-cal-day-head').size).to eq(1)
    end

    it 'renders compact (<= 30m) calendar blocks with clickable subject link, plain-text fallback, and project-only fallback' do
      join_org(user, member_role)
      open_project = create_project('Compact Open')
      closed_project = create_project('Compact Closed')
      grant_project_access(user, open_project, tickets: 'read_only', meetings: 'read_only', can_view_own: true)
      grant_project_access(user, closed_project, tickets: 'no_access', meetings: 'no_access', can_view_own: true)

      open_ticket = with_tenant { create(:ticket, organisation: organisation, project: open_project, creator: user, title: 'Clickable Compact Ticket') }
      closed_ticket = with_tenant { create(:ticket, organisation: organisation, project: closed_project, creator: user, title: 'Hidden Compact Ticket') }

      s_link = book_session(
        project: open_project, date: today, duration: 30, start_time: '09:00', end_time: '09:30', ticket: open_ticket
      )
      s_plain = book_session(
        project: closed_project, date: today, duration: 15, start_time: '10:00', end_time: '10:15', ticket: closed_ticket
      )
      s_no_subject = book_session(
        project: open_project, date: today, duration: 30, start_time: '11:00', end_time: '11:30', description: 'Internal work'
      )

      sign_in user
      get worklog_path

      expect(response).to have_http_status(:ok)

      link_block = doc.at_css(".zp-wl-block.zp-wl-block--compact[data-time-session-id='#{s_link.id}']")
      expect(link_block).to be_present
      link = link_block.at_css('.zp-wl-block-compact-label a.zp-wl-subject-link')
      expect(link).to be_present
      expect(link['data-turbo-frame']).to eq('_top')
      expect(link['title']).to include("##{open_ticket.number}", 'Clickable Compact Ticket')
      expect(link.text).to include("##{open_ticket.number}", 'Clickable Compact Ticket')

      plain_block = doc.at_css(".zp-wl-block.zp-wl-block--compact[data-time-session-id='#{s_plain.id}']")
      expect(plain_block).to be_present
      expect(plain_block.at_css('.zp-wl-block-compact-label a.zp-wl-subject-link')).to be_nil
      plain_text = plain_block.at_css('.zp-wl-block-compact-label .zp-wl-subject-text')
      expect(plain_text).to be_present
      expect(plain_text['title']).to include("##{closed_ticket.number}", 'Hidden Compact Ticket')
      expect(plain_text.text).to include('Hidden Compact Ticket')

      no_subject_block = doc.at_css(".zp-wl-block.zp-wl-block--compact[data-time-session-id='#{s_no_subject.id}']")
      expect(no_subject_block).to be_present
      expect(no_subject_block.at_css('.zp-wl-block-compact-label .zp-wl-block-project').text).to eq('Compact Open')
      expect(no_subject_block.at_css('.zp-wl-block-compact-label .zp-wl-block-subject')).to be_nil
    end
  end

  describe 'list view and default sorting' do
    it 'normalizes workweek to week, defaults weekly list to DESC with unscheduled last per day, and toggles to ASC' do
      join_org(user, admin_role)
      project = create_project('List Project')

      mon = Date.new(2026, 12, 7)
      wed = Date.new(2026, 12, 9)

      wed_early = book_session(project: project, date: wed, duration: 60, start_time: '08:00', end_time: '09:00')
      wed_late = book_session(project: project, date: wed, duration: 60, start_time: '14:00', end_time: '15:00')
      wed_unscheduled = book_session(project: project, date: wed, duration: 30, description: 'Wed unscheduled')
      mon_entry = book_session(project: project, date: mon, duration: 45, start_time: '10:00', end_time: '10:45')

      sign_in user
      get worklog_path(view: 'list', range: 'workweek')

      expect(response).to have_http_status(:ok)
      row_ids = doc.css('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
      # Weekly DESC: Wed newest day first (14:00, 08:00, unscheduled last), then Mon
      expect(row_ids).to eq([wed_late.id, wed_early.id, wed_unscheduled.id, mon_entry.id])

      # Toggle sort to ASC
      sort_href = doc.at_css('.zp-wl-sort-btn')['href']
      expect(sort_href).to include('sort=asc')
      get sort_href

      expect(response).to have_http_status(:ok)
      asc_row_ids = doc.css('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
      # Weekly ASC: Mon first, then Wed (08:00, 14:00, unscheduled last)
      expect(asc_row_ids).to eq([mon_entry.id, wed_early.id, wed_late.id, wed_unscheduled.id])

      # Range switch link back to day drops explicit sort so daily ASC default applies
      day_switch = doc.css('.zp-wl-segmented a').find { |a| a['href'].include?('range=day') }
      expect(day_switch['href']).not_to include('sort=')
    end

    it 'defaults daily list to ASC with unscheduled entries after timed entries' do
      join_org(user, admin_role)
      project = create_project('Daily List Project')

      late = book_session(project: project, date: today, duration: 60, start_time: '15:00', end_time: '16:00')
      early = book_session(project: project, date: today, duration: 60, start_time: '09:00', end_time: '10:00')
      unscheduled = book_session(project: project, date: today, duration: 30, description: 'Daily unscheduled')

      sign_in user
      get worklog_path(view: 'list', range: 'day')

      expect(response).to have_http_status(:ok)
      row_ids = doc.css('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
      expect(row_ids).to eq([early.id, late.id, unscheduled.id])
    end
  end

  describe 'subject link permissions' do
    it 'links readable tickets/meetings with turbo_frame _top and renders plain text when access is missing or archived' do
      join_org(user, member_role)

      open_project = create_project('Open Project')
      closed_project = create_project('Closed Areas')
      archived_project = create_project('Archived Project', archived: true)

      grant_project_access(user, open_project, tickets: 'read_only', meetings: 'read_only', can_view_own: true)
      grant_project_access(user, closed_project, tickets: 'no_access', meetings: 'no_access', can_view_own: true)
      grant_project_access(user, archived_project, tickets: 'read_only', meetings: 'read_only', can_view_own: true)

      open_ticket = with_tenant { create(:ticket, organisation: organisation, project: open_project, creator: user, title: 'Open Ticket') }
      open_meeting = with_tenant { create(:meeting, organisation: organisation, project: open_project, creator: user, title: 'Open Meeting') }
      closed_ticket = with_tenant { create(:ticket, organisation: organisation, project: closed_project, creator: user, title: 'Hidden Ticket') }
      archived_meeting = with_tenant { create(:meeting, organisation: organisation, project: archived_project, creator: user, title: 'Archived Meeting') }

      s_ticket_ok = book_session(project: open_project, date: today, duration: 60, start_time: '09:00', end_time: '10:00', ticket: open_ticket)
      s_meeting_ok = book_session(project: open_project, date: today, duration: 60, start_time: '10:00', end_time: '11:00', meeting: open_meeting)
      s_ticket_no = book_session(project: closed_project, date: today, duration: 60, start_time: '11:00', end_time: '12:00', ticket: closed_ticket)
      s_meeting_arch = book_session(project: archived_project, date: today, duration: 60, start_time: '12:00', end_time: '13:00', meeting: archived_meeting)

      sign_in user
      get worklog_path(view: 'list', range: 'day')

      expect(response).to have_http_status(:ok)

      row_ticket_ok = doc.at_css(".zp-wl-list-row[data-time-session-id='#{s_ticket_ok.id}']")
      link_ticket_ok = row_ticket_ok.at_css('a.zp-wl-subject-link')
      expect(link_ticket_ok).to be_present
      expect(link_ticket_ok['data-turbo-frame']).to eq('_top')
      expect(link_ticket_ok.text).to include("##{open_ticket.number}", 'Open Ticket')

      row_meeting_ok = doc.at_css(".zp-wl-list-row[data-time-session-id='#{s_meeting_ok.id}']")
      link_meeting_ok = row_meeting_ok.at_css('a.zp-wl-subject-link')
      expect(link_meeting_ok).to be_present
      expect(link_meeting_ok['data-turbo-frame']).to eq('_top')
      expect(link_meeting_ok.text).to include('Open Meeting')

      row_ticket_no = doc.at_css(".zp-wl-list-row[data-time-session-id='#{s_ticket_no.id}']")
      expect(row_ticket_no.at_css('a.zp-wl-subject-link')).to be_nil
      expect(row_ticket_no.at_css('.zp-wl-subject-text').text).to include('Hidden Ticket')

      row_meeting_arch = doc.at_css(".zp-wl-list-row[data-time-session-id='#{s_meeting_arch.id}']")
      expect(row_meeting_arch.at_css('a.zp-wl-subject-link')).to be_nil
      expect(row_meeting_arch.at_css('.zp-wl-subject-text').text).to include('Archived Meeting')
    end
  end

  describe 'invalid parameter handling and Turbo Frame requests' do
    it 'handles bogus view, range, sort, and malformed dates safely with HTTP 200' do
      join_org(user, admin_role)
      sign_in user

      get worklog_path(view: 'bogus', range: 'century', sort: 'random', date: '999999999-01-01')
      expect(response).to have_http_status(:ok)

      get "#{worklog_path}?date[]=2026-12-09"
      expect(response).to have_http_status(:ok)
    end

    it 'returns the workspace turbo-frame for Turbo Frame requests' do
      join_org(user, admin_role)
      sign_in user

      get worklog_path(view: 'list'), headers: { 'Turbo-Frame' => 'zeitenplus_worklog_workspace' }

      expect(response).to have_http_status(:ok)
      expect(doc.at_css('turbo-frame#zeitenplus_worklog_workspace')).to be_present
    end
  end

  describe 'Prosopite N+1 prevention' do
    def seed_rich_worklog!(role_type)
      if role_type == :admin
        join_org(user, admin_role)
      else
        join_org(user, member_role)
      end

      3.times do |idx|
        project = create_project("N+1 Project #{idx}")
        grant_project_access(user, project, tickets: 'read_only', meetings: 'read_only', can_view_own: true) if role_type == :member

        ticket = with_tenant { create(:ticket, organisation: organisation, project: project, creator: user, title: "T#{idx}") }
        meeting = with_tenant { create(:meeting, organisation: organisation, project: project, creator: user, title: "M#{idx}") }

        s1 = book_session(
          project: project, date: today, duration: 90, start_time: format('%02d:00', 8 + idx),
          end_time: format('%02d:30', 9 + idx), ticket: ticket
        )
        s2 = book_session(
          project: project, date: today, duration: 60, start_time: format('%02d:00', 12 + idx),
          end_time: format('%02d:00', 13 + idx), meeting: meeting
        )
        s3 = book_session(
          project: project, date: today, duration: 30, ticket: ticket, description: "Unscheduled #{idx}"
        )

        attach_tag(s1, "tag-#{idx}-a")
        attach_tag(s1, "tag-#{idx}-b")
        attach_tag(s2, "tag-#{idx}-c")
        attach_tag(s3, "tag-#{idx}-d")
      end
    end

    it 'fires zero N+1 queries for an account admin across calendar and list views' do
      seed_rich_worklog!(:admin)
      sign_in user

      Prosopite.resume
      get worklog_path(view: 'calendar', range: 'workweek')
      expect(response).to have_http_status(:ok)

      get worklog_path(view: 'list', range: 'week')
      expect(response).to have_http_status(:ok)
    end

    it 'fires zero N+1 queries for a non-admin member across calendar and list views' do
      seed_rich_worklog!(:member)
      sign_in user

      Prosopite.resume
      get worklog_path(view: 'calendar', range: 'workweek')
      expect(response).to have_http_status(:ok)

      get worklog_path(view: 'list', range: 'week')
      expect(response).to have_http_status(:ok)
    end
  end
end
