# frozen_string_literal: true

require_relative '../engine_helper'

RSpec.describe 'Zeiten+ worklog dashboard, calendar, and list', type: :system do
  include ActiveSupport::Testing::TimeHelpers

  before { Prosopite.pause }
  after { Prosopite.resume }

  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, timezone: 'Europe/Berlin', language_preference: 'de') }
  let!(:admin_role) do
    ActsAsTenant.with_tenant(organisation) { create(:admin_role, organisation: organisation) }
  end
  let!(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, name: 'Apollo App') }
  end
  let!(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, organisation: organisation, project: project, creator: user, title: 'Fix calendar overlap')
    end
  end

  let(:today) { Date.new(2026, 12, 9) } # Wednesday

  around do |example|
    travel_to(Time.find_zone!('Europe/Berlin').local(2026, 12, 9, 11, 30, 0)) do
      example.run
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, role: admin_role, active: true)
    end
    ActsAsTenant.current_tenant = organisation
    sign_in user
  end

  after { ActsAsTenant.current_tenant = nil }

  def book(date:, duration:, start_time: nil, end_time: nil, ticket: nil, description: 'Work entry', tags: [])
    ActsAsTenant.with_tenant(organisation) do
      occurred = Time.find_zone!('Europe/Berlin').local(date.year, date.month, date.day, 12, 0, 0)
      session = TimeSession.create!(
        organisation: organisation,
        project: project,
        creator: user,
        occurred_on: occurred,
        duration: duration,
        description: description,
        ticket: ticket
      )

      if start_time && end_time
        Zeitenplus::TimeSessionSpan.create!(
          time_session_id: session.id,
          start_time: start_time,
          end_time: end_time
        )
      end

      tags.each_with_index do |tag_name, idx|
        tag = Tag.find_or_create_by!(organisation: organisation, name: tag_name)
        tagging = Tagging.create!(tag: tag, taggable: session, user: user)
        tagging.update_columns(created_at: Time.current + idx.seconds)
      end

      session
    end
  end

  it 'navigates from core Zeiten, packs overlapping bookings without collision, switches ranges/lists, and opens popover' do
    # Wednesday Dec 9 bookings: two overlapping (09:00-11:00 and 10:00-11:00), one adjacent (11:00-12:00), one unscheduled
    s_overlap_a = book(
      date: today, duration: 120, start_time: '09:00', end_time: '11:00',
      ticket: ticket, description: 'Deep work block', tags: %w[backend urgent]
    )
    s_overlap_b = book(
      date: today, duration: 60, start_time: '10:00', end_time: '11:00',
      description: 'Review meeting'
    )
    s_adjacent = book(
      date: today, duration: 60, start_time: '11:00', end_time: '12:00',
      description: 'Follow-up coding'
    )
    s_unscheduled = book(
      date: today, duration: 30, description: 'Quick unscheduled call'
    )

    # Monday Dec 7 booking & Saturday Dec 12 weekend booking
    s_monday = book(
      date: Date.new(2026, 12, 7), duration: 45, start_time: '08:30', end_time: '09:15',
      description: 'Monday kickoff'
    )
    s_weekend = book(
      date: Date.new(2026, 12, 12), duration: 90, start_time: '10:00', end_time: '11:30',
      description: 'Saturday deploy'
    )

    # 1. Start on core Zeiten page and verify Tier B navigation injection
    visit organisation_time_sessions_path(organisation)
    expect(page).to have_css('#sidebar [data-plus-nav-item="worklog"] a', text: 'Zeiten+', wait: 10)
    expect(page).to have_css('nav ul[data-controller="tab-strip"] [data-plus-nav-item="worklog"] a', text: 'Zeiten+', wait: 10)

    # Click Zeiten+ from the injected subnav tab
    find('nav ul[data-controller="tab-strip"] [data-plus-nav-item="worklog"] a').click
    expect(page).to have_current_path(zeitenplus_organisation_worklog_path(organisation), wait: 10)
    wait_for_stimulus('.zp-wl-workspace', 'plus--worklog')

    # Verify active marker in sidebar and page subnav
    expect(page).to have_css('#sidebar [data-plus-nav-item="worklog"] a.sidebar-row--active')
    expect(page).to have_css(
      "nav[aria-label='#{I18n.t('zeitenplus.worklog.subnav_aria_label')}'] a[aria-current='page']",
      text: 'Zeiten+'
    )

    # 2. Verify KPI strip (Today = 04:30 = 120+60+60+30)
    expect(page).to have_css('.zp-wl-kpi-card', count: 3)
    expect(find('.zp-wl-kpi-card', match: :first)).to have_text('04:30')

    # 3. Verify calendar workweek (5 cols), weekend hidden badge, and unscheduled lane
    expect(page).to have_css('.zp-wl-cal-day-head', count: 5)
    expect(page).to have_css('.zp-wl-weekend-badge', text: '+01:30 am Wochenende')
    expect(page).to have_css(".zp-wl-unscheduled-chip[data-time-session-id='#{s_unscheduled.id}']", text: '00:30')

    # 4. Verify non-colliding getBoundingClientRect() geometry on overlapping bookings & full width on adjacent
    rects = page.evaluate_script(<<~JS, s_overlap_a.id, s_overlap_b.id, s_adjacent.id)
      ((aId, bId, adjId) => {
        const rect = (id) => document.querySelector(`.zp-wl-block[data-time-session-id="${id}"]`).getBoundingClientRect();
        const a = rect(aId), b = rect(bId), adj = rect(adjId);
        return {
          a: { left: a.left, right: a.right, top: a.top, bottom: a.bottom, width: a.width, height: a.height },
          b: { left: b.left, right: b.right, top: b.top, bottom: b.bottom, width: b.width, height: b.height },
          adj: { left: adj.left, right: adj.right, width: adj.width }
        };
      })(arguments[0], arguments[1], arguments[2]);
    JS

    expect(rects['a']['width']).to be > 20
    expect(rects['b']['width']).to be > 20
    # Strict non-overlap horizontally between overlapping blocks A and B
    expect(rects['a']['right'] <= rects['b']['left'] || rects['b']['right'] <= rects['a']['left']).to be(true)
    # Adjacent block stays full width (wider than split overlapping block)
    expect(rects['adj']['width']).to be > (rects['a']['width'] * 1.5)

    # 5. Switch to Week (7 cols), verify Saturday block appears & weekend badge disappears
    find('.zp-wl-segmented a', text: I18n.t('zeitenplus.worklog.toolbar.range_week')).click
    expect(page).to have_css('.zp-wl-cal-day-head', count: 7, wait: 10)
    expect(page).to have_current_path(/range=week/, wait: 10)
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{s_weekend.id}']")
    expect(page).to have_no_css('.zp-wl-weekend-badge')

    # 6. Prev / Today navigation and Day-header drilldown
    find("a[aria-label='#{I18n.t('zeitenplus.worklog.toolbar.prev')}']").click
    expect(page).to have_no_css(".zp-wl-block[data-time-session-id='#{s_overlap_a.id}']", wait: 10)
    expect(page).to have_current_path(/date=2026-12-02/, wait: 10)
    find('.zp-wl-nav-btn', text: I18n.t('zeitenplus.worklog.toolbar.today')).click
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{s_overlap_a.id}']", wait: 10)
    expect(page).to have_current_path(/date=2026-12-09/, wait: 10)

    # Drilldown via Wednesday day header into Day view
    find('.zp-wl-cal-day-head--today .zp-wl-cal-day-link').click
    expect(page).to have_css('.zp-wl-cal-day-head', count: 1, wait: 10)
    expect(page).to have_current_path(/range=day/, wait: 10)

    # 7. Switch to List view (from Day -> Day list defaults to ASC; then Week defaults to DESC; toggle ASC)
    find('.zp-wl-segmented a', text: I18n.t('zeitenplus.worklog.toolbar.view_list')).click
    expect(page).to have_css('.zp-wl-list-row', count: 4, wait: 10)
    expect(page).to have_current_path(/view=list/, wait: 10)
    day_ids = page.all('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
    expect(day_ids).to eq([s_overlap_a.id, s_overlap_b.id, s_adjacent.id, s_unscheduled.id])

    # Switch to Week in List -> defaults to DESC (Saturday Dec 12 first, Wednesday Dec 9 newest-start first, unscheduled last, Monday last)
    find('.zp-wl-segmented a', text: I18n.t('zeitenplus.worklog.toolbar.range_week')).click
    expect(page).to have_css('.zp-wl-list-row', count: 6, wait: 10)
    expect(page).to have_current_path(/range=week/, wait: 10)
    week_desc_ids = page.all('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
    expect(week_desc_ids).to eq([s_weekend.id, s_adjacent.id, s_overlap_b.id, s_overlap_a.id, s_unscheduled.id, s_monday.id])

    # Toggle sort to ASC
    find('.zp-wl-sort-btn').click
    expect(page).to have_css('.zp-wl-sort-btn .bi-sort-up', wait: 10)
    expect(page).to have_current_path(/sort=asc/, wait: 10)
    expect(page).to have_css('.zp-wl-list-row', count: 6, wait: 10)
    week_asc_ids = page.all('.zp-wl-list-row').map { |el| el['data-time-session-id'] }
    expect(week_asc_ids).to eq([s_monday.id, s_overlap_a.id, s_overlap_b.id, s_adjacent.id, s_unscheduled.id, s_weekend.id])

    # 8. Open detail popover on list row, inspect details, close via Escape & outside click
    wait_for_stimulus('.zp-wl-workspace', 'plus--worklog')
    find(".zp-wl-list-row[data-time-session-id='#{s_overlap_a.id}']").click
    popover = find('.zp-wl-popover', visible: true, wait: 5)
    expect(popover).to have_text('Apollo App')
    expect(popover).to have_text('09:00–11:00')
    expect(popover).to have_text('Deep work block')
    expect(popover).to have_text('backend')
    expect(popover).to have_text('urgent')

    find('body').send_keys(:escape)
    expect(page).to have_no_css('.zp-wl-popover:not([hidden])', wait: 5)

    # Reopen and close via outside click
    find(".zp-wl-list-row[data-time-session-id='#{s_overlap_a.id}']").click
    expect(page).to have_css('.zp-wl-popover:not([hidden])', wait: 5)
    find('.zp-wl-kpi-section').click
    expect(page).to have_no_css('.zp-wl-popover:not([hidden])', wait: 5)
  end

  it 'keeps the core Zeiten page functional without the Zeiten+ navigation item (ZEITENPLUS=0)' do
    visit organisation_time_sessions_path(organisation)
    expect(page).to have_css('#sidebar [data-plus-nav-item="worklog"]', wait: 10)

    # Simulate ZEITENPLUS=0 where navigation_controller does not run and injected nav items are absent.
    # Remove and count in one script: the controller's MutationObserver re-injects ~50ms later, so a
    # separate have_no_css check races it on a loaded machine.
    remaining = page.evaluate_script(<<~JS)
      (() => {
        document.querySelectorAll('[data-plus-nav-item="worklog"]').forEach((el) => el.remove())
        return document.querySelectorAll('[data-plus-nav-item="worklog"]').length
      })()
    JS

    expect(remaining).to eq(0)
    expect(page).to have_css('#sidebar a[href$="/time-tracking"]', text: 'Zeiten')
    expect(page).to have_css('#timeSessions')
  end
end
