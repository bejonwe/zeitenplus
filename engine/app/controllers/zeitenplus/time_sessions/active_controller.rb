# frozen_string_literal: true

module Zeitenplus
  module TimeSessions
    # Browser-session JSON endpoints for in-progress ("started work") time
    # tracking sessions. Inherits `::Organisations::BaseController` so normal
    # Devise login, active membership, tenant scoping, and Pundit enforcement apply.
    class ActiveController < ::Organisations::BaseController
      CLOCK = /\A(\d{1,2}):(\d{2})\z/

      rescue_from Pundit::NotAuthorizedError, with: :render_forbidden
      rescue_from ActiveRecord::RecordNotFound, with: :render_not_found

      def index
        sessions = policy_scope(Zeitenplus::ActiveTimeSession)
                   .where(organisation_id: current_organisation.id)
                   .includes(:project, :ticket, :meeting)
                   .order(created_at: :desc)

        nav = ::TimeSessionNavigationService.new(current_user, current_organisation)
        bookable_project_ids = nav.bookable_projects.pluck(:id)
        zone = current_user.time_zone
        now = zone.now

        render json: {
          active_time_sessions: sessions.map { |session| serialize(session) },
          bookable_project_ids: bookable_project_ids,
          time_zone: zone.tzinfo.name,
          server_date: zone.today.iso8601,
          server_time: now.strftime('%H:%M')
        }
      end

      def create
        project = current_organisation.projects.find(active_params[:project_id])
        record = Zeitenplus::ActiveTimeSession.new(
          organisation: current_organisation,
          user: current_user,
          project: project
        )
        authorize record, :create?

        return render_validation_errors(record) unless assign_subject(record, project)

        return unless assign_timing_and_text(record, default_now: true)

        if record.save
          render json: { active_time_session: serialize(record) }, status: :created
        else
          render_validation_errors(record)
        end
      end

      def update
        record = scoped_active_sessions.find(params[:id])
        authorize record, :update?

        return unless assign_timing_and_text(record, default_now: false)

        if record.save
          render json: { active_time_session: serialize(record) }, status: :ok
        else
          render_validation_errors(record)
        end
      end

      def destroy
        record = scoped_active_sessions.find(params[:id])
        authorize record, :destroy?

        record.destroy!
        head :no_content
      end

      def finish
        record = scoped_active_sessions.find(params[:id])
        authorize record, :finish?

        outcome = Zeitenplus::TimeSessions::ActiveFinish.call(
          active_session: record,
          actor: current_user,
          params: finish_params.to_h
        )

        if outcome.success?
          render json: {
            time_session_id: outcome.time_session.id,
            duration: outcome.time_session.duration,
            occurred_on: outcome.time_session.occurred_on.to_date.iso8601,
            start_time: clock(outcome.span&.start_time),
            end_time: clock(outcome.span&.end_time)
          }, status: :created
        else
          render json: { errors: outcome.errors }, status: :unprocessable_entity
        end
      end

      private

      def scoped_active_sessions
        policy_scope(Zeitenplus::ActiveTimeSession).where(organisation_id: current_organisation.id)
      end

      def active_params
        params.permit(:project_id, :ticket_id, :meeting_id, :occurred_on, :start_time, :description, :tag_list)
      end

      def finish_params
        params.permit(:occurred_on, :duration_string, :start_time, :end_time, :description, :tag_list)
      end

      def assign_subject(record, project)
        ticket_id = active_params[:ticket_id].to_s.strip.presence
        meeting_id = active_params[:meeting_id].to_s.strip.presence

        if ticket_id && meeting_id
          record.errors.add(:base, :single_subject)
          return false
        end

        if ticket_id
          ticket = project.tickets.find(ticket_id)
          authorize ticket, :show?
          record.ticket = ticket
        elsif meeting_id
          meeting = project.meetings.find(meeting_id)
          authorize meeting, :show?
          record.meeting = meeting
        end

        true
      end

      def assign_timing_and_text(record, default_now:)
        zone = current_user.time_zone

        if active_params.key?(:occurred_on)
          raw_date = active_params[:occurred_on].to_s.strip
          if raw_date.present?
            parsed_date = parse_date(raw_date)
            if parsed_date.nil?
              render json: { errors: [I18n.t('zeitenplus.time_sessions.active.invalid_date')] },
                     status: :unprocessable_entity
              return false
            end
            record.occurred_on = parsed_date
          elsif default_now
            record.occurred_on = zone.today
          end
        elsif default_now
          record.occurred_on = zone.today
        end

        if active_params.key?(:start_time)
          raw_time = active_params[:start_time].to_s.strip
          if raw_time.present?
            parsed_time = parse_clock(raw_time)
            if parsed_time.nil?
              render json: { errors: [I18n.t('zeitenplus.time_sessions.time_invalid')] },
                     status: :unprocessable_entity
              return false
            end
            record.start_time = parsed_time
          elsif default_now
            now = zone.now
            record.start_time = Time.utc(2000, 1, 1, now.hour, now.min)
          end
        elsif default_now
          now = zone.now
          record.start_time = Time.utc(2000, 1, 1, now.hour, now.min)
        end

        record.description = active_params[:description].to_s.strip.presence if active_params.key?(:description)
        record.tag_list = active_params[:tag_list].to_s if active_params.key?(:tag_list)
        true
      end

      def parse_date(raw)
        return nil unless raw.match?(/\A\d{4}-\d{2}-\d{2}\z/)

        Date.iso8601(raw)
      rescue ArgumentError
        nil
      end

      def parse_clock(raw)
        match = CLOCK.match(raw)
        return nil if match.nil?

        hours = match[1].to_i
        minutes = match[2].to_i
        return nil if hours > 23 || minutes > 59

        Time.utc(2000, 1, 1, hours, minutes)
      end

      def serialize(session)
        routes = Rails.application.routes.url_helpers
        project_policy = ::ProjectPolicy.new(current_user, session.project)
        can_read_ticket = session.ticket.present? && project_policy.area_access?(:tickets, :read)
        can_read_meeting = session.meeting.present? && project_policy.area_access?(:meetings, :read)

        {
          id: session.id,
          project_id: session.project_id,
          project_name: session.project.name,
          ticket_id: session.ticket_id,
          ticket_number: can_read_ticket ? session.ticket.number : nil,
          ticket_title: can_read_ticket ? session.ticket.title : nil,
          ticket_url: (routes.organisation_project_ticket_path(current_organisation, session.project, session.ticket) if can_read_ticket),
          meeting_id: session.meeting_id,
          meeting_title: can_read_meeting ? session.meeting.title : nil,
          meeting_url: (routes.organisation_project_meetings_path(current_organisation, session.project, meeting_id: session.meeting_id) if can_read_meeting),
          occurred_on: session.occurred_on.iso8601,
          start_time: clock(session.start_time),
          description: session.description,
          tag_list: session.tag_list,
          created_at: session.created_at.iso8601
        }
      end

      def clock(value)
        value&.strftime('%H:%M')
      end

      def render_validation_errors(record)
        render json: { errors: record.errors.full_messages }, status: :unprocessable_entity
      end

      def render_forbidden
        render json: { error: I18n.t('zeitenplus.errors.forbidden') }, status: :forbidden
      end

      def render_not_found
        render json: { error: I18n.t('zeitenplus.errors.not_found') }, status: :not_found
      end
    end
  end
end
