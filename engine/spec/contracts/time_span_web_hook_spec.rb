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
    File.read(LalabasePlus::Engine.root.join(path))
  end

  describe 'the Tier A controller hook' do
    let(:controller) { Organisations::TimeSessionsController }

    it 'is installed into the core controller after create and update' do
      expect(controller).to include(LalabasePlus::TimeSessions::SpanHook)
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
      expect(I18n.t('lalabase_plus.time_sessions.span.start_label', locale: :de)).to eq('Start')
      expect(I18n.t('lalabase_plus.time_sessions.span.end_label', locale: :de)).to eq('Ende')
      expect(I18n.t('lalabase_plus.time_sessions.span.start_label', locale: :en)).to eq('Start')
      expect(I18n.t('lalabase_plus.time_sessions.span.end_label', locale: :en)).to eq('End')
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
    paths = LalabasePlus::Engine.routes.routes.map { |route| route.path.spec.to_s }
    expect(paths).to include('/time_sessions/spans')
    expect(paths).to include('/time_sessions/:id/span')

    controller = LalabasePlus::TimeSessions::SpansController
    expect(controller.superclass).to eq(Organisations::BaseController)
  end
end
