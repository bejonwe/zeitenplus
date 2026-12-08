# frozen_string_literal: true

require_relative '../engine_helper'

# Contract pins for the Zeiten+ personal worklog dashboard.
# The engine may not modify core files (Tier C is forbidden), so every upstream
# controller, helper, partial, CSS token, and DOM selector that the worklog relies
# on is pinned here to fail loudly if upstream changes its surface.
RSpec.describe 'Zeiten+ worklog upstream contracts' do
  def core_source(path)
    File.read(Rails.root.join(path))
  end

  def engine_source(path)
    File.read(Zeitenplus::Engine.root.join(path))
  end

  describe 'controller, authorization, and presentation primitives' do
    it 'inherits Organisations::BaseController' do
      expect(Zeitenplus::WorklogController.superclass).to eq(Organisations::BaseController)
    end

    it 'uses TimeSessionNavigationService#can_show_all_time_sessions_menu? for menu/access gating' do
      service = TimeSessionNavigationService.instance_methods(false)
      expect(service).to include(:can_show_all_time_sessions_menu?)
    end

    it 'uses TimeSessionsHelper#time_session_subject_presentation and SUBJECT_ICONS' do
      expect(TimeSessionsHelper.instance_methods).to include(:time_session_subject_presentation)
      expect(TimeSessionsHelper::SUBJECT_ICONS).to eq(ticket: 'bi-list-task', meeting: 'bi-chat-quote')
      expect(TimeSessionsHelper::SubjectPresentation.members).to include(:icon, :reference, :title, :label, :path)
    end

    it 'uses AccessCheck::ProjectAccessService.accessible_project_ids with action/area keywords' do
      params = AccessCheck::ProjectAccessService.method(:accessible_project_ids).parameters
      expect(params).to include(%i[req user], %i[req organisation], %i[key action], %i[key area])
    end

    it 'keeps user timezone lookup via User#time_zone returning an IANA-backed zone' do
      expect(User.instance_methods).to include(:time_zone)
      expect(User.new.time_zone).to respond_to(:tzinfo)
      expect(User.new.time_zone.tzinfo).to respond_to(:name)
    end

    it 'formats durations through TimeSession.format_duration(minutes) as HH:MM' do
      expect(TimeSession.method(:format_duration).parameters).to eq([%i[req minutes]])
      expect(TimeSession.format_duration(0)).to eq('00:00')
      expect(TimeSession.format_duration(605)).to eq('10:05')
    end

    it 'parses anchor dates through TimeSessions::DateBound.call(value:) into ISO strings or nil' do
      expect(TimeSessions::DateBound.method(:call).parameters).to eq([%i[keyreq value]])
      expect(TimeSessions::DateBound.call(value: '2026-12-03')).to eq('2026-12-03')
      expect(TimeSessions::DateBound.call(value: 'not-a-date')).to be_nil
    end

    it 'gates the billings tab on TimeSessionGroupPolicy#index?, as core TIMES_TABS does' do
      expect(TimeSessionGroupPolicy.instance_methods).to include(:index?)
      billings = NavigationHelper::TIMES_TABS.find { |tab| tab[:key] == :billings }
      expect(billings).to include(
        label_key: 'navigation.times_tabs.billings',
        path_helper: :organisation_time_session_groups_path,
        policy: [TimeSessionGroup, :index?]
      )
      times = NavigationHelper::TIMES_TABS.find { |tab| tab[:key] == :times }
      expect(times).to include(label_key: 'navigation.times_tabs.times', path_helper: :organisation_time_sessions_path)
    end

    it 'keeps the time sessions and billings route helpers' do
      Rails.application.reload_routes_unless_loaded
      helpers = Rails.application.routes.url_helpers
      expect(helpers).to respond_to(:organisation_time_sessions_path, :organisation_time_session_groups_path)
    end
  end

  describe 'upstream partials and layout surfaces' do
    it 'keeps organisations/shared/_subnav locals contract intact' do
      subnav = core_source('app/views/organisations/shared/_subnav.html.erb')
      expect(subnav).to include('locals: (tabs:, active:, aria_label:, title:')
      expect(subnav).to include('data-controller="tab-strip"')
    end

    # navigation_controller.js documents that readers without billings access get no
    # Times strip (and so no injected Zeiten+ tab). Fail if core starts rendering a
    # one-tab bar, so the limitation note and the injection can be revisited.
    it 'renders no tab strip for a single tab (documented subnav injection limitation)' do
      subnav = core_source('app/views/organisations/shared/_subnav.html.erb')
      expect(subnav).to include('has_bar = tabs.size > 1')
    end

    it 'keeps sidebar, times link, and mobile/more DOM hooks expected by navigation_controller.js' do
      layout = core_source('app/views/layouts/application.html.erb')
      sidebar_nav = core_source('app/views/common/_navigation_application.html.erb')
      mobile_more = core_source('app/views/organisations/mobile_navigation/more.html.erb')
      nav_js = engine_source('app/javascript/controllers/plus/navigation_controller.js')

      expect(layout).to include('<aside id="sidebar"')
      expect(sidebar_nav).to include('organisation_time_sessions_path')
      expect(mobile_more).to include('class="mobile-destination')
      expect(mobile_more).to include('class="mobile-menu-list"')
      expect(mobile_more).to include('organisation_time_sessions_path')

      expect(nav_js).to include('sidebar: "#sidebar"')
      expect(nav_js).to include('sidebarTimesLink: \'#sidebar a[href$="/time-tracking"]\'')
      expect(nav_js).to include('subnavList: \'nav ul[data-controller="tab-strip"]\'')
      expect(nav_js).to include('mobileMoreContainer: ".mobile-destination"')
      expect(nav_js).to include('mobileMoreTimesLink: \'.mobile-destination ul.mobile-menu-list a[href*="/time-tracking"]\'')
      expect(nav_js).to include('injectedItem: \'[data-plus-nav-item="worklog"]\'')
    end

    it 'keeps theme CSS custom properties in application.tailwind.css' do
      tokens_css = core_source('app/assets/stylesheets/application.tailwind.css')

      %w[
        --cream-50 --cream-100 --cream-200 --cream-300 --cream-400
        --cream-500 --cream-600 --cream-700 --cream-800 --cream-900
        --ink --white --stroke --cobalt-50 --cobalt-300 --cobalt-600 --cobalt-700
        --purple-50 --purple-200 --purple-800 --btn-primary --info
        --wash-success-bg --wash-success-text --wash-danger-bg --wash-danger-text
        --wash-warning-bg --wash-warning-text
      ].each do |var|
        expect(tokens_css).to include("#{var}:"), "Expected upstream token #{var} in application.tailwind.css"
      end
    end
  end

  describe 'routing and precompiled assets' do
    it 'routes zeitenplus_organisation_worklog_path under /org/:organisation_id/zeiten-plus' do
      Rails.application.reload_routes_unless_loaded
      path = Rails.application.routes.url_helpers.zeitenplus_organisation_worklog_path('org-uuid')
      expect(path).to eq('/org/org-uuid/zeiten-plus')
      expect(path).to start_with('/org/')
    end

    it 'adds engine stylesheets to Sprockets paths and precompile list' do
      expect(Rails.application.config.assets.paths.map(&:to_s))
        .to include(Zeitenplus::Engine.root.join('app/assets/stylesheets').to_s)
      expect(Rails.application.config.assets.precompile).to include('zeitenplus/worklog.css')
    end
  end

  describe 'locales and date format guard' do
    it 'defines complete de and en worklog locales and named date formats' do
      %i[de en].each do |locale|
        %i[
          zeitenplus_day_heading zeitenplus_day_short zeitenplus_weekday
          zeitenplus_day_num zeitenplus_range_start zeitenplus_range_bound zeitenplus_month_year
        ].each do |fmt|
          expect(I18n.t("date.formats.#{fmt}", locale: locale, fallback: false)).to be_present
        end

        %w[
          zeitenplus.worklog.title
          zeitenplus.worklog.nav_label
          zeitenplus.worklog.kpi.today
          zeitenplus.worklog.kpi.yesterday
          zeitenplus.worklog.kpi.this_week
          zeitenplus.worklog.kpi.previous_week
          zeitenplus.worklog.kpi.this_month
          zeitenplus.worklog.kpi.previous_month
          zeitenplus.worklog.toolbar.view_calendar
          zeitenplus.worklog.toolbar.view_list
          zeitenplus.worklog.toolbar.range_day
          zeitenplus.worklog.toolbar.range_workweek
          zeitenplus.worklog.toolbar.range_week
          zeitenplus.worklog.toolbar.sort_asc
          zeitenplus.worklog.toolbar.sort_desc
          zeitenplus.worklog.entry.billed_badge
          zeitenplus.worklog.entry.unbilled_badge
          zeitenplus.worklog.popover.close
          navigation.times_tabs.times
          navigation.times_tabs.billings
          flash.time_sessions.no_overview_permission
        ].each do |key|
          value = I18n.t(key, locale: locale, fallback: false)
          expect(value).to be_present
          expect(value.downcase).not_to include('translation missing')
        end
      end

      # Consistency with core billing vocabulary: never "Rechnung" for billed state.
      expect(I18n.t('zeitenplus.worklog.entry.billed_badge', locale: :de, fallback: false)).not_to match(/\brechnung\b/i)
    end

    it 'uses no hardcoded locale-bound strftime formats in worklog helper or views' do
      files = [Zeitenplus::Engine.root.join('app/helpers/zeitenplus/worklog_helper.rb').to_s] +
              Dir[Zeitenplus::Engine.root.join('app/views/zeitenplus/worklog/**/*.erb').to_s]
      iso_format = /\A(?:%Y(?:-%m(?:-%d)?)?)?(?:[ T]?%H:%M(?::%S)?)?(?: UTC)?\z/

      files.each do |file|
        source = File.read(file).gsub(/<%#.*?%>/m, '').lines.grep_v(/\A\s*#/).join
        source.scan(/\bstrftime\(\s*(['"])(.*?)\1\s*\)/).map(&:last).each do |format|
          expect(format).to match(iso_format), "Found locale-bound strftime(#{format.inspect}) in #{file}"
        end
      end
    end
  end
end
