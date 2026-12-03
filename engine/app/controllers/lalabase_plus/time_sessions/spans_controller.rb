# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The web enhancement's two read endpoints (R1 §5):
    #
    #   GET /api/plus/time_sessions/:id/span     one entry's span (edit prefill)
    #   GET /api/plus/time_sessions/spans?ids=…  one page of spans (list)
    #
    # Both ride the normal browser session: inheriting ::Organisations::BaseController
    # gives login, the active membership check and the tenant. The caller's
    # TimeSessionPolicy is the door — `policy_scope` narrows to what this person
    # may see, and a record outside it is a 404 exactly like a missing one.
    # `organisation_id` is part of every request (the enhancement reads it from
    # /org/:id/…), so a multi-organisation user reads the organisation they are
    # looking at.
    class SpansController < ::Organisations::BaseController
      # One list page holds at most 50 rows with a handful of bookings each; the
      # cap keeps a hand-written request from turning into a whole-table read.
      MAX_IDS = 200

      # GET /api/plus/time_sessions/:id/span
      def show
        session = scoped_sessions.find(params[:id])
        authorize session, :show?

        render json: span_payload(session)
      end

      # GET /api/plus/time_sessions/spans?ids=a,b,c
      def index
        sessions = policy_scope(::TimeSession)
                   .where(organisation_id: current_organisation.id, id: requested_ids)
                   .includes(:plus_time_session_span)

        spans = sessions.each_with_object({}) do |session, result|
          span = session.plus_time_session_span
          next if span.nil?

          result[session.id] = { start_time: clock(span.start_time), end_time: clock(span.end_time) }
        end

        render json: { spans: spans }
      end

      private

      def scoped_sessions
        policy_scope(::TimeSession).where(organisation_id: current_organisation.id)
      end

      def requested_ids
        params[:ids].to_s.split(',').map(&:strip).reject(&:blank?).uniq.first(MAX_IDS)
      end

      def span_payload(session)
        { time_session_id: session.id }.merge(span_fields(session))
      end

      # An entry without a span answers with nulls rather than a 404: the edit
      # form then simply stays empty and the core form saves as before.
      def span_fields(session)
        span = session.plus_time_session_span
        { start_time: clock(span&.start_time), end_time: clock(span&.end_time) }
      end

      def clock(value)
        value&.strftime('%H:%M')
      end
    end
  end
end
