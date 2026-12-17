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

  let(:today) { Time.find_zone!('Europe/Berlin').today }

  around do |example|
    # Pick a Wednesday in the future relative to real wall-clock time so
    # Chrome's Date.now() stays before the server's Devise session-timeout deadline.
    wednesday = Time.find_zone!('Europe/Berlin').today.next_occurring(:wednesday)
    travel_to(Time.find_zone!('Europe/Berlin').local(wednesday.year, wednesday.month, wednesday.day, 11, 30, 0)) do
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

  def book(date:, duration:, start_time: nil, end_time: nil, ticket: nil, meeting: nil, description: 'Work entry', tags: [])
    ActsAsTenant.with_tenant(organisation) do
      occurred = Time.find_zone!('Europe/Berlin').local(date.year, date.month, date.day, 12, 0, 0)
      session = TimeSession.create!(
        organisation: organisation,
        project: project,
        creator: user,
        occurred_on: occurred,
        duration: duration,
        description: description,
        ticket: ticket,
        meeting: meeting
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

    # Monday booking & Saturday weekend booking
    s_monday = book(
      date: today - 2, duration: 45, start_time: '08:30', end_time: '09:15',
      description: 'Monday kickoff'
    )
    s_weekend = book(
      date: today + 3, duration: 90, start_time: '10:00', end_time: '11:30',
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
    expect(page).to have_current_path(/date=#{Regexp.escape((today - 7).iso8601)}/, wait: 10)
    find('.zp-wl-nav-btn', text: I18n.t('zeitenplus.worklog.toolbar.today')).click
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{s_overlap_a.id}']", wait: 10)
    expect(page).to have_current_path(/date=#{Regexp.escape(today.iso8601)}/, wait: 10)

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

  it 'keeps calendar blocks and the unscheduled axis label unclipped across durations and overlaps' do
    user.update!(language_preference: 'en')
    billed_group = ActsAsTenant.with_tenant(organisation) do
      create(:time_session_group, :billed, organisation: organisation, creator: user)
    end

    short_block = book(
      date: today, duration: 45, start_time: '08:00', end_time: '08:45',
      ticket: ticket, description: 'Short morning sync', tags: %w[ops]
    )
    overlap_long = book(
      date: today, duration: 120, start_time: '09:00', end_time: '11:00',
      ticket: ticket, description: 'Deep work block with long details and two tags', tags: %w[backend urgent]
    )
    overlap_short = book(
      date: today, duration: 60, start_time: '10:00', end_time: '11:00',
      ticket: ticket, description: 'Design review', tags: %w[design]
    )
    ninety_billed = ActsAsTenant.with_tenant(organisation) do
      occurred = Time.find_zone!('Europe/Berlin').local(today.year, today.month, today.day, 12, 0, 0)
      session = TimeSession.create!(
        organisation: organisation,
        project: project,
        creator: user,
        occurred_on: occurred,
        duration: 90,
        description: 'Billed 90m implementation block',
        ticket: ticket,
        billed: true,
        billed_at: Time.current,
        time_session_group: billed_group
      )
      Zeitenplus::TimeSessionSpan.create!(time_session_id: session.id, start_time: '11:15', end_time: '12:45')
      tag = Tag.find_or_create_by!(organisation: organisation, name: 'frontend')
      Tagging.create!(tag: tag, taggable: session, user: user)
      session
    end
    unscheduled = book(
      date: today, duration: 30, description: 'Unscheduled call'
    )
    compact_thirty_ticket = book(
      date: today, duration: 30, start_time: '13:00', end_time: '13:30',
      ticket: ticket, description: 'Compact 30m ticket entry'
    )
    compact_fifteen_ticket = book(
      date: today, duration: 15, start_time: '14:00', end_time: '14:15',
      ticket: ticket, description: 'Compact 15m ticket entry'
    )
    compact_project_only = book(
      date: today, duration: 30, start_time: '15:00', end_time: '15:30',
      description: 'Compact 30m project-only entry'
    )
    compact_overlap_a = book(
      date: today, duration: 30, start_time: '16:00', end_time: '16:30',
      ticket: ticket, description: 'Compact overlap A'
    )
    compact_overlap_b = book(
      date: today, duration: 30, start_time: '16:00', end_time: '16:30',
      ticket: ticket, description: 'Compact overlap B'
    )

    page.driver.browser.manage.window.resize_to(1440, 1080)
    visit zeitenplus_organisation_worklog_path(organisation)
    wait_for_stimulus('.zp-wl-workspace', 'plus--worklog')
    expect(page).to have_css(".zp-wl-unscheduled-chip[data-time-session-id='#{unscheduled.id}']", wait: 10)
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{ninety_billed.id}']", wait: 10)
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{compact_overlap_b.id}']", wait: 10)

    inspect_layout = <<~JS
      (() => {
        const axis = document.querySelector('.zp-wl-unscheduled-axis');
        const axisOverflow = axis ? axis.scrollWidth > axis.clientWidth + 1 : true;

        const blocks = Array.from(document.querySelectorAll('.zp-wl-block')).map((block) => {
          const blockRect = block.getBoundingClientRect();
          const head = block.querySelector('.zp-wl-block-head');
          const headOverflow = head ? head.scrollWidth > head.clientWidth + 1 : false;

          const rowChecks = Array.from(block.children)
            .filter((child) => {
              if (child.tagName === 'TEMPLATE') return false;
              return getComputedStyle(child).display !== 'none';
            })
            .map((child) => {
              const r = child.getBoundingClientRect();
              return {
                cls: child.className,
                height: r.height,
                bottomOverflow: r.bottom - blockRect.bottom,
                rightOverflow: r.right - blockRect.right
              };
            });

          const compactLabel = block.querySelector('.zp-wl-block-compact-label');
          const compactLink = block.querySelector('.zp-wl-block-compact-label a.zp-wl-subject-link');
          const compactProject = block.querySelector('.zp-wl-block-compact-label .zp-wl-block-project');
          const duration = block.querySelector('.zp-wl-block-duration');

          return {
            id: block.dataset.timeSessionId,
            blockHeight: blockRect.height,
            blockWidth: blockRect.width,
            blockScrollOverflow: block.scrollWidth > block.clientWidth + 1,
            headOverflow,
            rowChecks,
            compactLabelDisplay: compactLabel ? getComputedStyle(compactLabel).display : null,
            compactLabelBorderLeftWidth: compactLabel ? getComputedStyle(compactLabel).borderLeftWidth : null,
            compactLinkDisplay: compactLink ? getComputedStyle(compactLink).display : null,
            compactLinkWidth: compactLink ? compactLink.getBoundingClientRect().width : 0,
            compactProjectDisplay: compactProject ? getComputedStyle(compactProject).display : null,
            compactProjectWidth: compactProject ? compactProject.getBoundingClientRect().width : 0,
            durationDisplay: duration ? getComputedStyle(duration).display : null
          };
        });

        return { axisOverflow, blocks };
      })()
    JS

    geometry = page.evaluate_script(inspect_layout)

    expect(geometry['axisOverflow']).to be(false)
    expect(geometry['blocks'].map { |b| b['id'] }).to include(
      short_block.id, overlap_long.id, overlap_short.id, ninety_billed.id,
      compact_thirty_ticket.id, compact_fifteen_ticket.id, compact_project_only.id,
      compact_overlap_a.id, compact_overlap_b.id
    )

    geometry['blocks'].each do |block|
      expect(block['headOverflow']).to be(false), "Header overflowed in block #{block.inspect}"
      expect(block['blockScrollOverflow']).to be(false), "Block horizontally overflowed in #{block.inspect}"
      block['rowChecks'].each do |row|
        expect(row['bottomOverflow']).to be <= 0.5, "Row #{row['cls']} clipped at bottom in #{block.inspect}"
        expect(row['rightOverflow']).to be <= 0.5, "Row #{row['cls']} clipped at right in #{block.inspect}"
        expect(row['height']).to be >= 12, "Row #{row['cls']} was vertically squished in #{block.inspect}"
      end
    end

    blocks_by_id = geometry['blocks'].index_by { |b| b['id'] }
    [compact_thirty_ticket.id, compact_fifteen_ticket.id].each do |id|
      blk = blocks_by_id.fetch(id)
      expect(blk['compactLabelDisplay']).not_to eq('none')
      expect(blk['compactLabelBorderLeftWidth']).to eq('1px')
      expect(blk['compactLinkDisplay']).not_to eq('none')
      expect(blk['compactLinkWidth']).to be > 20
      expect(blk['compactProjectDisplay']).to eq('none')
    end

    project_only_blk = blocks_by_id.fetch(compact_project_only.id)
    expect(project_only_blk['compactLabelDisplay']).not_to eq('none')
    expect(project_only_blk['compactProjectDisplay']).not_to eq('none')
    expect(project_only_blk['compactProjectWidth']).to be > 20

    [compact_overlap_a.id, compact_overlap_b.id].each do |id|
      blk = blocks_by_id.fetch(id)
      expect(blk['compactLabelDisplay']).to eq('none')
    end

    # Switch to Week (7 cols): duration hides on narrow compact columns while ticket link stays visible
    find('.zp-wl-segmented a', text: /\A#{Regexp.escape(I18n.t('zeitenplus.worklog.toolbar.range_week', locale: :en))}\b/).click
    expect(page).to have_css('.zp-wl-cal-day-head', count: 7, wait: 10)
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{compact_thirty_ticket.id}']", wait: 10)
    week_blocks = page.evaluate_script(inspect_layout)['blocks'].index_by { |b| b['id'] }
    week_compact = week_blocks.fetch(compact_thirty_ticket.id)
    expect(week_compact['durationDisplay']).to eq('none')
    expect(week_compact['compactLinkDisplay']).not_to eq('none')
    expect(week_compact['compactLinkWidth']).to be > 20

    # Switch to Day (1 col): wide compact block shows both project and clickable ticket link
    find('.zp-wl-segmented a', text: /\A#{Regexp.escape(I18n.t('zeitenplus.worklog.toolbar.range_day', locale: :en))}\z/).click
    expect(page).to have_css('.zp-wl-cal-day-head', count: 1, wait: 10)
    expect(page).to have_css(".zp-wl-block[data-time-session-id='#{compact_thirty_ticket.id}']", wait: 10)
    day_blocks = page.evaluate_script(inspect_layout)['blocks'].index_by { |b| b['id'] }
    day_compact = day_blocks.fetch(compact_thirty_ticket.id)
    expect(day_compact['compactProjectDisplay']).not_to eq('none')
    expect(day_compact['compactProjectWidth']).to be > 20
    expect(day_compact['compactLinkDisplay']).not_to eq('none')
    expect(day_compact['compactLinkWidth']).to be > 20

    # Clicking time opens popover; clicking ticket link navigates to ticket without opening popover
    wait_for_stimulus('.zp-wl-workspace', 'plus--worklog')
    find(".zp-wl-block[data-time-session-id='#{compact_thirty_ticket.id}'] .zp-wl-block-time").click
    expect(page).to have_css('.zp-wl-popover:not([hidden])', wait: 5)
    find('body').send_keys(:escape)
    expect(page).to have_no_css('.zp-wl-popover:not([hidden])', wait: 5)

    find(".zp-wl-block[data-time-session-id='#{compact_thirty_ticket.id}'] a.zp-wl-subject-link").click
    expect(page).to have_current_path(
      %r{/projects/#{Regexp.escape(project.id)}/tickets(?:/#{Regexp.escape(ticket.id)}|\?.*ticket_id=#{Regexp.escape(ticket.id)})},
      wait: 10
    )
    expect(page).to have_text(ticket.title, wait: 10)
  end

  it 'keeps the meeting link visible in calendar blocks of every duration', :aggregate_failures do
    user.update!(language_preference: 'en')
    meeting = ActsAsTenant.with_tenant(organisation) do
      create(:meeting, organisation: organisation, project: project, creator: user, title: 'Customer weekly sync')
    end

    # 31 and 37 render compact (one line), 38 is the first stacked (medium) block,
    # 45 and 50 are the short medium blocks that used to drop their subject row.
    meeting_blocks = {
      31 => book(date: today, duration: 31, start_time: '08:00', end_time: '08:31', meeting: meeting),
      37 => book(date: today, duration: 37, start_time: '09:00', end_time: '09:37', meeting: meeting),
      38 => book(date: today, duration: 38, start_time: '10:00', end_time: '10:38', meeting: meeting),
      45 => book(date: today, duration: 45, start_time: '11:00', end_time: '11:45', meeting: meeting),
      50 => book(date: today, duration: 50, start_time: '12:00', end_time: '12:50', meeting: meeting),
      60 => book(date: today, duration: 60, start_time: '13:00', end_time: '14:00', meeting: meeting),
      90 => book(date: today, duration: 90, start_time: '14:00', end_time: '15:30', meeting: meeting)
    }
    project_only = book(date: today, duration: 45, start_time: '16:00', end_time: '16:45', description: 'No subject')

    inspect_subjects = <<~JS
      (() => Array.from(document.querySelectorAll('.zp-wl-block')).map((block) => {
        const blockRect = block.getBoundingClientRect();
        const visible = (el) => {
          if (!el) return false;
          const rect = el.getBoundingClientRect();
          return getComputedStyle(el).display !== 'none' && rect.width > 20 && rect.height >= 10 &&
            rect.bottom <= blockRect.bottom + 0.5 && rect.right <= blockRect.right + 0.5;
        };
        const projects = Array.from(block.querySelectorAll('.zp-wl-block-project'));
        return {
          id: block.dataset.timeSessionId,
          linkVisible: visible(block.querySelector('a.zp-wl-subject-link')),
          projectVisible: projects.some((el) => visible(el))
        };
      }))()
    JS

    page.driver.browser.manage.window.resize_to(1440, 1080)

    [
      [nil, 5],
      [I18n.t('zeitenplus.worklog.toolbar.range_week', locale: :en), 7],
      [I18n.t('zeitenplus.worklog.toolbar.range_day', locale: :en), 1]
    ].each do |range_label, column_count|
      if range_label
        find('.zp-wl-segmented a', text: /\A#{Regexp.escape(range_label)}\b/).click
      else
        visit zeitenplus_organisation_worklog_path(organisation)
      end
      expect(page).to have_css('.zp-wl-cal-day-head', count: column_count, wait: 10)
      expect(page).to have_css(".zp-wl-block[data-time-session-id='#{project_only.id}']", wait: 10)

      by_id = page.evaluate_script(inspect_subjects).index_by { |block| block['id'] }
      meeting_blocks.each do |minutes, session|
        message = "#{minutes}m meeting block hid its link in a #{column_count}-column calendar"
        expect(by_id.fetch(session.id)['linkVisible']).to be(true), message
      end
      expect(by_id.fetch(project_only.id)['projectVisible']).to be(true)
    end

    wait_for_stimulus('.zp-wl-workspace', 'plus--worklog')
    find(".zp-wl-block[data-time-session-id='#{meeting_blocks.fetch(45).id}'] a.zp-wl-subject-link").click
    expect(page).to have_current_path(
      %r{/projects/#{Regexp.escape(project.id)}/meetings\?.*meeting_id=#{Regexp.escape(meeting.id)}}, wait: 10
    )
    expect(page).to have_no_css('.zp-wl-popover:not([hidden])')
  end
end
