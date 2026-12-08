# frozen_string_literal: true

require_relative '../engine_helper'

# End-to-end Chrome specs for:
# * core time-list create/edit modal & span display (+ ZEITENPLUS=0 fallback)
# * ticket capture dialog layout geometry & bidirectional start/end/duration math
# * in-progress ("started work") sessions across ticket header, dialog, sidebar, and worklog
RSpec.describe 'Time entry UI, bidirectional spans, and active work', type: :system do
  before { Prosopite.pause }
  after { Prosopite.resume }

  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, timezone: 'Europe/Berlin', language_preference: 'de') }
  let!(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, name: 'Apollo App') }
  end
  let!(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, organisation: organisation, project: project, creator: user, title: 'Redesign time popup')
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation,
                          role: create(:admin_role, organisation: organisation), active: true)
    end
    ActsAsTenant.current_tenant = organisation
    sign_in user
  end

  after { ActsAsTenant.current_tenant = nil }

  let(:list_path) { organisation_time_sessions_path(organisation, project_id_filter: project.id, date_range: 'all') }
  let(:ticket_path) { organisation_project_ticket_path(organisation, project, ticket) }
  let(:edit_title) { I18n.t('views.organisations.time_sessions.index_table.edit_tooltip') }

  def open_capture_modal
    visit list_path
    wait_for_stimulus('#timeSessions', 'time-sessions-index')
    find('[data-action="click->time-sessions-index#openModal"]', match: :first).click
    expect(page).to have_css('#time_session_form')
    expect(page).to have_css('#time_session_form input[name="plus[start_time]"]', visible: :all, wait: 10)
  end

  def open_ticket_dialog
    visit ticket_path
    expect(page).to have_css(".js-time-chip-#{ticket.id} > button", wait: 10)
    find(".js-time-chip-#{ticket.id} > button").click
    expect(page).to have_css('turbo-frame[id^="subject_time_popover_"] [data-controller~="time-session-form"]', wait: 10)
    expect(page).to have_css('turbo-frame[id^="subject_time_popover_"] input[name="plus[start_time]"]', wait: 10)
  end

  # Native time inputs do not always take Selenium's key sequence reliably; the
  # value and the input event are what the enhancement listens for.
  def set_field(scope, name, value)
    page.execute_script(<<~JS, scope, name, value)
      const root = document.querySelector(arguments[0])
      const input = root.querySelector(`[name="${arguments[1]}"]`)
      input.value = arguments[2]
      input.dispatchEvent(new Event("input", { bubbles: true }))
    JS
  end

  def input_value(scope, name)
    page.evaluate_script(<<~JS, scope, name)
      document.querySelector(arguments[0]).querySelector(`[name="${arguments[1]}"]`).value
    JS
  end

  def choose_project_and_description(description)
    within('#time_session_form') do
      find('select[name="time_session[project_id]"]').select(project.name)
      fill_in 'time_session[description]', with: description
    end
  end

  def session_for(description)
    ActsAsTenant.with_tenant(organisation) { TimeSession.find_by(description: description) }
  end

  describe 'core time list modals and ZEITENPLUS=0 fallback' do
    it 'creates an entry with start/end, shows the range, and edits the span' do
      description = 'Span-Formular-Spec'

      open_capture_modal
      choose_project_and_description(description)
      set_field('#time_session_form', 'plus[start_time]', '14:00')
      set_field('#time_session_form', 'plus[end_time]', '15:30')

      page.document.synchronize do
        expect(input_value('#time_session_form', 'time_session[duration_string]')).to eq('01:30')
      end

      within('#time_session_form') { find('button[type="submit"]').click }

      expect(page).to have_css('[data-time-session-row-time-session-id-value]', visible: :all, wait: 10)

      session = session_for(description)
      expect(session).to be_present

      span = Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)
      expect(span).to be_present
      expect(span.start_time.strftime('%H:%M')).to eq('14:00')
      expect(span.end_time.strftime('%H:%M')).to eq('15:30')

      wait_for_stimulus('[data-controller~="ticket-group"]', 'ticket-group')
      find('[data-controller~="ticket-group"] button[aria-label]', match: :first).click
      expect(page).to have_css('[data-ticket-group-target="sessions"]:not(.hidden)', visible: :all, wait: 3)
      expect(page).to have_text('14:00–15:30', wait: 3)
      row = find("#time_session_#{session.id}")
      row.hover
      row.find(%([title="#{edit_title}"]), visible: :all).click

      overlay = "#time-session-overlay-#{session.id}"
      expect(page).to have_css(%(#{overlay} input[name="plus[start_time]"]), visible: :all, wait: 10)

      page.document.synchronize do
        expect(input_value(overlay, 'plus[start_time]')).to eq('14:00')
        expect(input_value(overlay, 'plus[end_time]')).to eq('15:30')
      end

      set_field(overlay, 'plus[end_time]', '16:15')
      page.document.synchronize do
        expect(input_value(overlay, 'time_session[duration_string]')).to eq('02:15')
      end

      within(overlay) { find('button[type="submit"]').click }

      expect(page).to have_css('[data-plus-span]', text: '14:00–16:15', visible: :all, wait: 10)
      expect(span.reload.end_time.strftime('%H:%M')).to eq('16:15')
    end

    it 'saves with the core form alone when the enhancement is not there (ZEITENPLUS=0)' do
      description = 'Kern-Formular-Spec'

      open_capture_modal
      choose_project_and_description(description)
      page.execute_script("document.querySelectorAll('#time_session_form [data-plus-time-span]').forEach((el) => el.remove())")

      within('#time_session_form') do
        fill_in 'time_session[duration_string]', with: '0:45'
        find('button[type="submit"]').click
      end

      expect(page).to have_css('[data-time-session-row-time-session-id-value]', visible: :all, wait: 10)

      session = session_for(description)
      expect(session).to be_present
      expect(session.duration).to eq(45)
      expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
    end
  end

  describe 'ticket dialog UI, geometry, and bidirectional calculation' do
    let(:frame_sel) { "#subject_time_popover_#{ticket.id}" }

    it 'renders unclipped fields, computes end from start+duration and duration from start+end, edits, and clears spans' do
      open_ticket_dialog

      # Verify geometry: no crushed date/time fields or horizontal clipping inside form pane.
      geometry = page.evaluate_script(<<~JS, frame_sel)
        ((sel) => {
          const frame = document.querySelector(sel);
          const pane = frame.querySelector('[data-zp-te-form-pane="true"]').getBoundingClientRect();
          const rect = (q) => frame.querySelector(q).getBoundingClientRect();
          const date = rect('input[name="time_session[occurred_on]"]');
          const dur = rect('input[name="time_session[duration_string]"]');
          const start = rect('input[name="plus[start_time]"]');
          const end = rect('input[name="plus[end_time]"]');
          const desc = rect('[name="time_session[description]"]');
          const submit = rect('button[type="submit"]');
          return {
            pane: { left: pane.left, right: pane.right, top: pane.top, bottom: pane.bottom },
            widths: { date: date.width, dur: dur.width, start: start.width, end: end.width, desc: desc.width },
            bounds: [date, dur, start, end, desc, submit].map((r) => ({
              left: r.left, right: r.right, top: r.top, bottom: r.bottom
            }))
          };
        })(arguments[0]);
      JS

      expect(geometry['widths']['date']).to be >= 100
      expect(geometry['widths']['start']).to be >= 90
      expect(geometry['widths']['end']).to be >= 90
      expect(geometry['widths']['desc']).to be >= 200
      geometry['bounds'].each do |box|
        expect(box['left']).to be >= geometry['pane']['left'] - 1
        expect(box['right']).to be <= geometry['pane']['right'] + 1
        expect(box['top']).to be >= geometry['pane']['top'] - 1
        expect(box['bottom']).to be <= geometry['pane']['bottom'] + 1
      end

      # Start + Duration -> derives End; quick chip recalculates End live.
      set_field(frame_sel, 'plus[start_time]', '09:45')
      set_field(frame_sel, 'time_session[duration_string]', '00:30')
      page.document.synchronize do
        expect(input_value(frame_sel, 'plus[end_time]')).to eq('10:15')
      end

      within(frame_sel) do
        find('.zp-te-chip', text: '1h').click
      end
      page.document.synchronize do
        expect(input_value(frame_sel, 'time_session[duration_string]')).to eq('01:00')
        expect(input_value(frame_sel, 'plus[end_time]')).to eq('10:45')
      end

      set_field(frame_sel, 'time_session[description]', 'Dialog Bidirectional Test')
      within(frame_sel) { find('button[type="submit"]').click }

      expect(page).to have_css("#{frame_sel} [data-plus-span]", text: '09:45–10:45', wait: 10)
      expect(page).to have_css('.time-session-card [data-plus-span]', text: '09:45–10:45', visible: :all, wait: 10)

      session = session_for('Dialog Bidirectional Test')
      expect(session.duration).to eq(60)
      span = Zeitenplus::TimeSessionSpan.find_by!(time_session_id: session.id)
      expect(span.start_time.strftime('%H:%M')).to eq('09:45')
      expect(span.end_time.strftime('%H:%M')).to eq('10:45')

      # Click entry in review list to enter Edit mode.
      find("#{frame_sel} [class*='[grid-area:list]'] a[href*='edit=#{session.id}']").click
      expect(page).to have_css("#{frame_sel} [form='subject_time_delete_form']", wait: 10)
      expect(page).to have_css("#{frame_sel} input[name='plus[start_time]']", wait: 10)

      page.document.synchronize do
        expect(input_value(frame_sel, 'plus[start_time]')).to eq('09:45')
        expect(input_value(frame_sel, 'plus[end_time]')).to eq('10:45')
        expect(input_value(frame_sel, 'time_session[duration_string]')).to eq('1:00')
      end

      # Verify Speichern, Abbrechen, and Löschen are all unclipped inside form pane.
      edit_actions_inside = page.evaluate_script(<<~JS, frame_sel)
        ((sel) => {
          const frame = document.querySelector(sel);
          const pane = frame.querySelector('[data-zp-te-form-pane="true"]').getBoundingClientRect();
          const save = frame.querySelector('button[type="submit"]').getBoundingClientRect();
          const cancel = frame.querySelector('.zp-te-actions a').getBoundingClientRect();
          const del = frame.querySelector('[form="subject_time_delete_form"]').getBoundingClientRect();
          return [save, cancel, del].every((r) =>
            r.left >= pane.left - 1 && r.right <= pane.right + 1 &&
            r.top >= pane.top - 1 && r.bottom <= pane.bottom + 1
          );
        })(arguments[0]);
      JS
      expect(edit_actions_inside).to be(true)

      # Changing End recalculates Duration; changing Duration recalculates End.
      set_field(frame_sel, 'plus[end_time]', '11:15')
      page.document.synchronize do
        expect(input_value(frame_sel, 'time_session[duration_string]')).to eq('01:30')
      end

      set_field(frame_sel, 'time_session[duration_string]', '00:45')
      page.document.synchronize do
        expect(input_value(frame_sel, 'plus[end_time]')).to eq('10:30')
      end

      # Reversed times show error and block submission.
      set_field(frame_sel, 'plus[start_time]', '11:00')
      set_field(frame_sel, 'plus[end_time]', '10:00')
      find("#{frame_sel} [data-controller~='time-session-form'] button[type='submit']:not([form])").click
      expect(page).to have_css("#{frame_sel} .zp-te-hint--error", wait: 3)
      expect(session.reload.duration).to eq(60)

      # Save valid 09:45 - 10:30.
      set_field(frame_sel, 'plus[start_time]', '09:45')
      set_field(frame_sel, 'plus[end_time]', '10:30')
      find("#{frame_sel} [data-controller~='time-session-form'] button[type='submit']:not([form])").click

      expect(page).to have_css("#{frame_sel} [data-plus-span]", text: '09:45–10:30', wait: 10)
      expect(session.reload.duration).to eq(45)
      expect(span.reload.end_time.strftime('%H:%M')).to eq('10:30')

      # Clear span via clear button and save.
      find("#{frame_sel} [class*='[grid-area:list]'] a[href*='edit=#{session.id}']").click
      expect(page).to have_css("#{frame_sel} input[name='plus[start_time]']", wait: 10)
      expect(page).to have_css("#{frame_sel} .zp-te-clear-btn:not([hidden])", wait: 10)
      find("#{frame_sel} .zp-te-clear-btn").click
      expect(input_value(frame_sel, 'plus[start_time]')).to eq('')
      expect(input_value(frame_sel, 'plus[end_time]')).to eq('')

      find("#{frame_sel} [data-controller~='time-session-form'] button[type='submit']:not([form])").click
      expect(page).to have_no_css("#{frame_sel} [data-plus-span]", wait: 10)
      expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
      expect(session.reload.duration).to eq(45)

      # Close dialog and toggle timeline time sessions visible to verify cleared timeline entry.
      find("#{frame_sel} .zp-te-close-btn").click
      expect(page).to have_no_css('#zp-te-backdrop', wait: 5)
      find('[data-timeline-filter-target="stateWord"]').click
      find('[data-timeline-filter-target="timeToggleButton"]').click
      expect(page).to have_css('.time-session-card', text: 'Dialog Bidirectional Test', wait: 10)
      expect(page).to have_no_css('.time-session-card [data-plus-span]', wait: 5)
    end
  end

  describe 'in-progress ("started work") sessions' do
    it 'starts from ticket header, finishes via ticket dialog, and supports starting/finishing via sidebar and worklog' do
      # 1. Start directly from the ticket header button.
      visit ticket_path
      expect(page).to have_css('.zp-te-timer-trigger', wait: 10)
      find('.zp-te-timer-trigger').click

      expect(page).to have_css('.zp-te-timer-pill', wait: 10)
      expect(page).to have_css('#sidebar .zp-te-sidebar-card', text: ticket.title, wait: 10)

      active = Zeitenplus::ActiveTimeSession.find_by!(user: user, ticket: ticket)
      expect(active.start_time_string).to match(/\A\d{2}:\d{2}\z/)

      # Click Beenden on the header pill -> opens dialog prefilled -> finish booking.
      find('.zp-te-timer-pill').click
      frame_sel = "#subject_time_popover_#{ticket.id}"
      expect(page).to have_css("#{frame_sel} input[name='plus[start_time]']", wait: 10)

      page.document.synchronize do
        expect(input_value(frame_sel, 'plus[start_time]')).to eq(active.start_time_string)
        expect(input_value(frame_sel, 'plus[active_time_session_id]')).to eq(active.id)
      end

      set_field(frame_sel, 'plus[start_time]', '09:00')
      set_field(frame_sel, 'plus[end_time]', '09:45')
      set_field(frame_sel, 'time_session[description]', 'Header Quick Timer Booking')
      within(frame_sel) { find('button[type="submit"]').click }

      expect(page).to have_css("#{frame_sel} [data-plus-span]", text: '09:00–09:45', wait: 10)
      expect(page).to have_css('.zp-te-timer-trigger', wait: 10)
      expect(page).to have_no_css('#sidebar .zp-te-sidebar-card', wait: 10)
      expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_nil

      booked = session_for('Header Quick Timer Booking')
      expect(booked.duration).to eq(45)
      expect(booked.plus_time_session_span.start_time.strftime('%H:%M')).to eq('09:00')

      # Close the dialog and confirm timeline entry visibly shows the span badge.
      find("#{frame_sel} .zp-te-close-btn").click
      expect(page).to have_no_css('#zp-te-backdrop', wait: 5)
      find('[data-timeline-filter-target="stateWord"]').click
      find('[data-timeline-filter-target="timeToggleButton"]').click
      expect(page).to have_css('.time-session-card [data-plus-span]', text: '09:00–09:45', wait: 10)

      # 2. Start from inside the ticket dialog with custom start time & description (no duration).
      find(".js-time-chip-#{ticket.id} > button").click
      expect(page).to have_css("#{frame_sel} .zp-te-start-btn", wait: 10)

      set_field(frame_sel, 'plus[start_time]', '08:15')
      set_field(frame_sel, 'time_session[description]', 'Deep debugging')
      find("#{frame_sel} .zp-te-start-btn").click

      expect(page).to have_css('.zp-te-timer-pill', text: 'seit 08:15', wait: 10)
      expect(page).to have_css('#sidebar .zp-te-sidebar-card', text: 'seit 08:15', wait: 10)

      # 3. Navigate to Zeiten+ worklog and verify active banner + sidebar card, then finish via sidebar modal.
      visit zeitenplus_organisation_worklog_path(organisation)
      expect(page).to have_css('[data-zp-active-slot="worklog"] .zp-te-active-banner', text: ticket.title, wait: 10)
      expect(page).to have_css('[data-zp-active-slot="worklog"] .zp-te-active-banner', text: 'seit 08:15', wait: 10)
      expect(page).to have_css('#sidebar .zp-te-sidebar-card', text: 'seit 08:15', wait: 10)

      find('#sidebar .zp-te-sidebar-btn--stop').click
      expect(page).to have_css('.zp-te-finish-modal', wait: 10)
      page.document.synchronize do
        expect(input_value('.zp-te-finish-modal', 'start_time')).to eq('08:15')
        expect(input_value('.zp-te-finish-modal', 'description')).to eq('Deep debugging')
      end

      set_field('.zp-te-finish-modal', 'end_time', '09:45')
      page.document.synchronize do
        expect(input_value('.zp-te-finish-modal', 'duration_string')).to eq('01:30')
      end

      find('.zp-te-finish-submit').click
      expect(page).to have_no_css('.zp-te-finish-modal', wait: 10)
      expect(page).to have_no_css('#sidebar .zp-te-sidebar-card', wait: 10)
      expect(Zeitenplus::ActiveTimeSession.where(user: user)).to be_empty

      finished = session_for('Deep debugging')
      expect(finished).to be_present
      expect(finished.duration).to eq(90)
      expect(finished.plus_time_session_span.start_time.strftime('%H:%M')).to eq('08:15')
      expect(finished.plus_time_session_span.end_time.strftime('%H:%M')).to eq('09:45')

      # 4. Start and discard an active session without booking.
      visit ticket_path
      find('.zp-te-timer-trigger').click
      expect(page).to have_css('#sidebar .zp-te-sidebar-card', wait: 10)
      find('#sidebar .zp-te-sidebar-btn--discard').click
      expect(page).to have_no_css('#sidebar .zp-te-sidebar-card', wait: 10)
      expect(page).to have_css('.zp-te-timer-trigger', wait: 10)
      expect(Zeitenplus::ActiveTimeSession.where(user: user)).to be_empty
    end

    it 'adds a quick Start working button on every ticket row that starts at now with no description without navigating' do
      second_ticket = ActsAsTenant.with_tenant(organisation) do
        create(:ticket, organisation: organisation, project: project, creator: user, title: 'Background task ticket')
      end

      visit ticket_path
      expect(page).to have_css('.zp-te-timer-trigger', text: 'Arbeit starten', wait: 10)

      row_sel = "tr.ticket-row[data-ticket-id='#{second_ticket.id}']"
      expect(page).to have_css("tr.ticket-row[data-ticket-id='#{ticket.id}'] .zp-te-row-start-btn", wait: 10)
      expect(page).to have_css("#{row_sel} .zp-te-row-start-btn", wait: 10)

      find("#{row_sel} .zp-te-row-start-btn").click

      expect(page).to have_css("#{row_sel} .zp-te-row-running-pill", wait: 10)
      expect(page).to have_css('#sidebar .zp-te-sidebar-card', text: second_ticket.title, wait: 10)
      # Detail pane must remain on the original ticket without navigating away.
      expect(page).to have_css('#ticket-header', text: ticket.title)

      started = Zeitenplus::ActiveTimeSession.find_by!(user: user, ticket: second_ticket)
      expect(started.start_time_string).to match(/\A\d{2}:\d{2}\z/)
      expect(started.description).to be_nil

      # Clicking the running pill on the row opens Quick Finish and books the session.
      find("#{row_sel} .zp-te-row-running-pill").click
      expect(page).to have_css('.zp-te-finish-modal', text: second_ticket.title, wait: 10)
      set_field('.zp-te-finish-modal', 'start_time', '10:00')
      set_field('.zp-te-finish-modal', 'end_time', '10:25')
      find('.zp-te-finish-submit').click

      expect(page).to have_no_css('.zp-te-finish-modal', wait: 10)
      expect(page).to have_css("#{row_sel} .zp-te-row-start-btn", wait: 10)
      expect(Zeitenplus::ActiveTimeSession.find_by(id: started.id)).to be_nil

      finished = ActsAsTenant.with_tenant(organisation) { TimeSession.find_by!(ticket: second_ticket) }
      expect(finished.duration).to eq(25)
      expect(finished.description).to be_nil
      expect(finished.plus_time_session_span.start_time.strftime('%H:%M')).to eq('10:00')
      expect(finished.plus_time_session_span.end_time.strftime('%H:%M')).to eq('10:25')
    end
  end
end
