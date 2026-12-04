# frozen_string_literal: true

module Zeitenplus
  class WorklogController < ::Organisations::BaseController
    helper ::Zeitenplus::WorklogHelper

    before_action :authorize_worklog_access, only: :index

    def index
      @today = current_user.time_zone.today
      base_scope = policy_scope(::TimeSession).where(
        organisation_id: current_organisation.id,
        creator_id: current_user.id
      )
      @kpi_cards = ::Zeitenplus::Worklog::Summary.call(scope: base_scope, today: @today)
      @worklog = ::Zeitenplus::Worklog::Query.call(
        scope: base_scope,
        user: current_user,
        organisation: current_organisation,
        params: query_params,
        today: @today
      )
      @calendar = ::Zeitenplus::Worklog::CalendarLayout.call(result: @worklog) if @worklog.view == 'calendar'
    end

    private

    def authorize_worklog_access
      return if ::TimeSessionNavigationService.new(current_user, current_organisation).can_show_all_time_sessions_menu?

      flash[:alert] = t('flash.time_sessions.no_overview_permission')
      redirect_to organisation_root_path(organisation_id: current_organisation.id)
    end

    def query_params
      params.permit(:view, :range, :date, :sort).to_h
    end
  end
end
