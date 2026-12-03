# frozen_string_literal: true

require_relative '../engine_helper'

# S7.4 end to end in Chrome: the real web form gains two optional time inputs,
# typing both fills the duration, an edit prefills them and moves the span, and
# the time list prints the range beside the duration.
#
# The last example simulates `LALABASE_PLUS=0` without booting twice: it removes
# the enhancement's fields from the rendered core form and saves with the core
# fields only. That is exactly the page the core renders when the engine is off.
RSpec.describe 'Start and end in the web time form', type: :system do
  before { Prosopite.pause }
  after { Prosopite.resume }

  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let!(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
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
  let(:edit_title) { I18n.t('views.organisations.time_sessions.index_table.edit_tooltip') }

  def open_capture_modal
    visit list_path
    wait_for_stimulus('#timeSessions', 'time-sessions-index')
    find('[data-action="click->time-sessions-index#openModal"]', match: :first).click
    expect(page).to have_css('#time_session_form')
    expect(page).to have_css('#time_session_form input[name="plus[start_time]"]', visible: :all, wait: 10)
  end

  # Native time inputs do not always take Selenium's key sequence reliably; the
  # value and the input event are what the enhancement listens for.
  def set_clock(scope, name, value)
    page.execute_script(<<~JS, scope, name, value)
      const root = document.querySelector(arguments[0])
      const input = root.querySelector(`input[name="${arguments[1]}"]`)
      input.value = arguments[2]
      input.dispatchEvent(new Event("input", { bubbles: true }))
    JS
  end

  def input_value(scope, name)
    page.evaluate_script(<<~JS, scope, name)
      document.querySelector(arguments[0]).querySelector(`input[name="${arguments[1]}"]`).value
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

  it 'creates an entry with start/end, shows the range, and edits the span' do
    description = 'Span-Formular-Spec'

    open_capture_modal
    choose_project_and_description(description)
    set_clock('#time_session_form', 'plus[start_time]', '14:00')
    set_clock('#time_session_form', 'plus[end_time]', '15:30')

    page.document.synchronize do
      expect(input_value('#time_session_form', 'time_session[duration_string]')).to eq('01:30')
    end

    within('#time_session_form') { find('button[type="submit"]').click }

    # The list is the answer to the save. The row (folded away by default) still
    # carries the batched range; expanding it is what makes it visible.
    expect(page).to have_css('[data-time-session-row-time-session-id-value]', visible: :all, wait: 10)

    session = session_for(description)
    expect(session).to be_present

    span = LalabasePlus::TimeSessionSpan.find_by(time_session_id: session.id)
    expect(span).to be_present
    expect(span.start_time.strftime('%H:%M')).to eq('14:00')
    expect(span.end_time.strftime('%H:%M')).to eq('15:30')

    # Edit through the pencil of the list's own edit overlay.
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

    set_clock(overlay, 'plus[end_time]', '16:15')
    page.document.synchronize do
      expect(input_value(overlay, 'time_session[duration_string]')).to eq('02:15')
    end

    within(overlay) { find('button[type="submit"]').click }

    expect(page).to have_css('[data-plus-span]', text: '14:00–16:15', visible: :all, wait: 10)
    expect(span.reload.end_time.strftime('%H:%M')).to eq('16:15')
  end

  it 'saves with the core form alone when the enhancement is not there (LALABASE_PLUS=0)' do
    description = 'Kern-Formular-Spec'

    open_capture_modal
    choose_project_and_description(description)
    # The state of the page with the engine off: the two extra fields are gone.
    page.execute_script("document.querySelectorAll('#time_session_form [data-plus-time-span]').forEach((el) => el.remove())")

    within('#time_session_form') do
      fill_in 'time_session[duration_string]', with: '0:45'
      find('button[type="submit"]').click
    end

    expect(page).to have_css('[data-time-session-row-time-session-id-value]', visible: :all, wait: 10)

    session = session_for(description)
    expect(session).to be_present
    expect(session.duration).to eq(45)
    expect(LalabasePlus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
  end
end
