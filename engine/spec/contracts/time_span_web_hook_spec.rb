# frozen_string_literal: true

require_relative '../engine_helper'

# The contract behind S7.4's Tier B enhancement and its Tier A hook. The engine
# may not edit the core view or controller, so it attaches to names that
# upstream can rename. This spec fails at sync time instead of breaking
# silently in a browser:
#
# * the time form still carries the controller/target the enhancement looks for,
# * the list row still carries the id the batched read collects,
# * the core controller still has `create`/`update` and the `@time_session` the
#   after_action reads,
# * the two extra fields stay OUTSIDE `time_session[...]`, so core strong
#   parameters remain untouched,
# * the selector objects in the engine's modules are the ones the view uses.
RSpec.describe 'plus time span web enhancement' do
  def core_source(path)
    File.read(Rails.root.join(path))
  end

  def engine_source(path)
    File.read(Zeitenplus::Engine.root.join(path))
  end

  describe 'the Tier A controller hook' do
    let(:controller) { Organisations::TimeSessionsController }

    it 'is installed into the core controller after create and update' do
      expect(controller).to include(Zeitenplus::TimeSessions::SpanHook)
      expect(controller._process_action_callbacks.map(&:filter)).to include(:plus_save_span)
    end

    it 'still reads @time_session from core actions named create and update' do
      source = core_source('app/controllers/organisations/time_sessions_controller.rb')

      expect(source).to include('def create')
      expect(source).to include('def update')
      expect(source).to include('@time_session = build_time_session')
      expect(source.scan('time_session: @time_session').size).to be >= 2
    end

    it 'leaves the core strong parameters alone' do
      source = core_source('app/controllers/organisations/time_sessions_controller.rb')
      permitted = source[/def time_session_params.*?end/m]

      expect(permitted).not_to include(':start_time', ':end_time')
      expect(permitted).to include(':duration_string', ':occurred_on')
    end
  end

  describe 'the core time form' do
    let(:form) { core_source('app/views/organisations/time_sessions/_form.html.erb') }
    let(:fields) { core_source('app/views/organisations/time_sessions/_form_fields.html.erb') }
    let(:module_source) { engine_source('app/javascript/controllers/plus/time_span_controller.js') }

    it 'carries the controller and duration target the enhancement finds' do
      expect(form).to include('controller: "time-session-form"')
      expect(fields).to include('time_session_form_target: "durationInput"')
    end

    it 'pins those names in the selector object' do
      expect(module_source).to include('form: \'[data-controller~="time-session-form"]\'')
      expect(module_source).to include('duration: \'[data-time-session-form-target="durationInput"]\'')
      expect(module_source).to include('start: \'input[name="plus[start_time]"]\'')
      expect(module_source).to include('end: \'input[name="plus[end_time]"]\'')
    end

    it 'sends the two fields outside time_session[...]' do
      expect(module_source).to include('buildField("plus[start_time]"')
      expect(module_source).to include('buildField("plus[end_time]"')
      expect(module_source).not_to include('time_session[start_time]')
      expect(module_source).not_to include('time_session[end_time]')
    end

    it 'labels the fields in both engine locales' do
      expect(I18n.t('zeitenplus.time_sessions.span.start_label', locale: :de)).to eq('Start')
      expect(I18n.t('zeitenplus.time_sessions.span.end_label', locale: :de)).to eq('Ende')
      expect(I18n.t('zeitenplus.time_sessions.span.start_label', locale: :en)).to eq('Start')
      expect(I18n.t('zeitenplus.time_sessions.span.end_label', locale: :en)).to eq('End')
      expect(module_source).to include('de: { start: "Start", end: "Ende" }')
      expect(module_source).to include('en: { start: "Start", end: "End" }')
    end
  end

  describe 'the time list rows' do
    let(:desktop) { core_source('app/views/organisations/time_sessions/_session_line.html.erb') }
    let(:mobile) { core_source('app/views/organisations/time_sessions/_mobile_session_card.html.erb') }
    let(:module_source) { engine_source('app/javascript/controllers/plus/time_span_list_controller.js') }

    it 'carry the time-session id the batched read collects' do
      expect(desktop).to include('data-time-session-row-time-session-id-value')
      expect(mobile).to include('data-time-session-row-time-session-id-value')
    end

    it 'pins the row selector in the engine module' do
      expect(module_source).to include('row: "[data-time-session-row-time-session-id-value]"')
      expect(module_source).to include('span: "[data-plus-span]"')
    end
  end

  it 'uses the session-authenticated engine routes, not the token API' do
    Rails.application.reload_routes_unless_loaded
    paths = Zeitenplus::Engine.routes.routes.map { |route| route.path.spec.to_s }
    expect(paths).to include('/time_sessions/spans')
    expect(paths).to include('/time_sessions/:id/span')

    controller = Zeitenplus::TimeSessions::SpansController
    expect(controller.superclass).to eq(Organisations::BaseController)
  end

  describe 'the subject dialog, timeline, and active-work contracts' do
    it 'keeps SubjectTimeSummaryComponent and popover markup hooks' do
      component_rb = core_source('app/components/subject_time_summary_component.rb')
      component = core_source('app/components/subject_time_summary_component.html.erb')
      popover = core_source('app/views/organisations/time_sessions/_subject_popover.html.erb')
      popover_form = core_source('app/views/organisations/time_sessions/_subject_popover_form.html.erb')

      expect(component_rb).to include('subject_time_popover_')
      expect(component_rb).to include('js-time-chip-')
      expect(component).to include('data-controller="neo-inline-popover"')
      expect(component).to include('data-neo-inline-popover-target="panel"')

      expect(popover).to include('[grid-area:form]')
      expect(popover).to include('[grid-area:summary]')
      expect(popover).to include('[grid-area:list]')
      expect(popover).to include('rounded-xl')

      expect(popover_form).to include("controller: 'time-session-form'")
      expect(popover_form).to include("time_session_form_target: 'durationInput'")
      expect(popover_form).to include('occurred_on')
      expect(popover_form).to include('description')
    end

    it 'keeps NeoTimeSessionComponent quiet timeline hooks' do
      timeline_rb = core_source('app/components/neo_time_session_component.rb')
      timeline = core_source('app/components/neo_time_session_component.html.erb')
      expect(timeline_rb).to include('time-session-card')
      expect(timeline).to include('class="col-start-2')
    end

    it 'keeps TimeSessionNavigationService#bookable_projects for active work gating' do
      expect(TimeSessionNavigationService.instance_methods(false)).to include(:bookable_projects)
    end

    it 'exposes the active-work routes under Organisations::BaseController' do
      Rails.application.reload_routes_unless_loaded
      paths = Zeitenplus::Engine.routes.routes.map { |route| route.path.spec.to_s }
      expect(paths).to include('/time_sessions/active')
      expect(paths).to include('/time_sessions/active/:id')
      expect(paths).to include('/time_sessions/active/:id/finish')

      controller = Zeitenplus::TimeSessions::ActiveController
      expect(controller.superclass).to eq(Organisations::BaseController)
    end

    it 'has the plus_active_time_sessions table and safe foreign keys' do
      model = Zeitenplus::ActiveTimeSession
      expect(model.table_name).to eq('plus_active_time_sessions')
      expect(model.column_names).to include('organisation_id', 'user_id', 'project_id', 'ticket_id',
                                            'meeting_id', 'occurred_on', 'start_time', 'description', 'tag_list')

      fks = ActiveRecord::Base.connection.foreign_keys(model.table_name).index_by(&:to_table)
      expect(fks.fetch('organisations').on_delete).to eq(:cascade)
      expect(fks.fetch('users').on_delete).to eq(:cascade)
      expect(fks.fetch('projects').on_delete).to eq(:cascade)
      expect(fks.fetch('tickets').on_delete).to eq(:nullify)
      expect(fks.fetch('meetings').on_delete).to eq(:nullify)
    end

    it 'keeps upstream ticket row, card, overview, and header hooks for quick start buttons' do
      desktop_row = core_source('app/views/organisations/tickets/_ticket_row_dynamic.html.erb')
      kanban_card = core_source('app/views/organisations/tickets/_kanban_card.html.erb')
      mobile_row = core_source('app/views/organisations/tickets/_ticket_row_mobile.html.erb')
      overview_bucket = core_source('app/views/overview/_my_open_tickets_bucket.html.erb')
      ticket_header = core_source('app/views/organisations/tickets/_ticket_header_show.html.erb')
      list_row_js = core_source('app/javascript/controllers/list_row_controller.js')

      expect(desktop_row).to include('ticket-row', 'data-ticket-id', 'data-list-row-url-value', 'data-column="title"')
      expect(kanban_card).to include('kanban-card', 'data-ticket-id', 'data-list-row-url-value')
      expect(mobile_row).to include('mobile-ticket-row', 'data-ticket-id', 'mobile-ticket-title')
      expect(overview_bucket).to include('divide-y', 'organisation_project_ticket_path')
      expect(ticket_header).to include('id="ticket-header"', 'data-move-ticket-modal-preflight-url')
      expect(list_row_js).to include('closest("a, button,')
    end
  end
end
