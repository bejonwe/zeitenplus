# frozen_string_literal: true

module Zeitenplus
  module TimeSessions
    # Converts an in-progress `Zeitenplus::ActiveTimeSession` into a persisted
    # core `TimeSession` (plus optional `Zeitenplus::TimeSessionSpan`) in one
    # database transaction, deleting the active session only once the booking
    # and optional span succeed.
    class ActiveFinish
      CLOCK = /\A(\d{1,2}):(\d{2})\z/

      Outcome = Struct.new(:success, :time_session, :span, :errors, keyword_init: true) do
        def success?
          success
        end
      end

      def self.call(active_session:, actor:, params: {})
        new(active_session: active_session, actor: actor, params: params).call
      end

      def initialize(active_session:, actor:, params: {})
        @active_session = active_session
        @actor = actor
        @params = (params || {}).to_h.symbolize_keys
      end

      def call
        start_t, start_invalid = parse_start_time
        end_t, end_invalid = parse_end_time
        return failure(I18n.t('zeitenplus.time_sessions.time_invalid')) if start_invalid || end_invalid
        return failure(I18n.t('zeitenplus.time_sessions.end_not_after_start')) if start_t && end_t && end_t <= start_t

        duration_raw = @params[:duration_string].to_s.strip
        incomplete_msg = I18n.t('zeitenplus.time_sessions.incomplete_time_range')
        return failure(incomplete_msg) if end_t && start_t.nil? && duration_raw.blank?

        occurred_on, date_invalid = parse_occurred_on
        return failure(I18n.t('zeitenplus.time_sessions.active.invalid_date')) if date_invalid

        execute_transaction(occurred_on: occurred_on, start_t: start_t, end_t: end_t, duration_raw: duration_raw)
      end

      private

      def execute_transaction(occurred_on:, start_t:, end_t:, duration_raw:)
        outcome = nil

        ::TimeSession.transaction do
          @active_session.lock!
          session = build_time_session(occurred_on: occurred_on, start_t: start_t, end_t: end_t, duration_raw: duration_raw)

          result = ::Actors::SaveTimeSession.call(
            time_session: session,
            attributes: {},
            group_change: { requested: false, group: nil },
            current_user: @actor
          )

          unless result.success?
            errors = result.errors.presence || session.errors.full_messages
            outcome = failure(*errors)
            raise ActiveRecord::Rollback
          end

          saved_session = result.resource
          span = write_span(saved_session, start_t: start_t, end_t: end_t)
          @active_session.destroy!
          outcome = Outcome.new(success: true, time_session: saved_session, span: span, errors: [])
        end

        outcome || failure(I18n.t('services.save_time_session.generic_error'))
      rescue ActiveRecord::RecordNotFound
        failure(I18n.t('zeitenplus.errors.not_found'))
      rescue ActiveRecord::RecordInvalid => e
        failure(*e.record.errors.full_messages)
      end

      def build_time_session(occurred_on:, start_t:, end_t:, duration_raw:)
        session = ::TimeSession.new(
          organisation: @active_session.organisation,
          project: @active_session.project,
          creator: @actor,
          ticket: @active_session.ticket,
          meeting: @active_session.meeting,
          occurred_on: occurred_on.in_time_zone,
          description: resolved_description
        )

        if duration_raw.present?
          session.duration_string = duration_raw
        elsif start_t && end_t
          session.duration = minutes_between(start_t, end_t)
        end

        tags = resolved_tags
        session.tag_list = tags unless tags.nil?
        session
      end

      def write_span(session, start_t:, end_t:)
        return nil if start_t.nil?

        derived_end = if end_t && minutes_between(start_t, end_t) == session.duration.to_i
                        end_t
                      else
                        candidate = start_t + session.duration.to_i.minutes
                        return nil if candidate.to_date != start_t.to_date

                        candidate
                      end

        Zeitenplus::TimeSessionSpan.create!(
          time_session_id: session.id,
          start_time: start_t,
          end_time: derived_end
        )
      end

      def parse_start_time
        return [normalize_time(@active_session.start_time), false] unless @params.key?(:start_time)

        parse_clock(@params[:start_time])
      end

      def parse_end_time
        return [nil, false] unless @params.key?(:end_time)

        parse_clock(@params[:end_time])
      end

      def parse_occurred_on
        return [@active_session.occurred_on, false] unless @params.key?(:occurred_on)

        raw = @params[:occurred_on].to_s.strip
        return [@active_session.occurred_on, false] if raw.empty?
        return [nil, true] unless raw.match?(/\A\d{4}-\d{2}-\d{2}\z/)

        [Date.iso8601(raw), false]
      rescue ArgumentError
        [nil, true]
      end

      def resolved_description
        value = @params.key?(:description) ? @params[:description] : @active_session.description
        value.to_s.strip.presence
      end

      def resolved_tags
        value = @params.key?(:tag_list) ? @params[:tag_list] : @active_session.tag_list
        value&.to_s
      end

      def parse_clock(raw)
        text = raw.to_s.strip
        return [nil, false] if text.empty?

        match = CLOCK.match(text)
        return [nil, true] if match.nil?

        hours = match[1].to_i
        minutes = match[2].to_i
        return [nil, true] if hours > 23 || minutes > 59

        [Time.utc(2000, 1, 1, hours, minutes), false]
      end

      def normalize_time(value)
        return nil if value.nil?

        Time.utc(2000, 1, 1, value.hour, value.min)
      end

      def minutes_between(start_t, end_t)
        ((end_t - start_t) / 60).to_i
      end

      def failure(*messages)
        Outcome.new(success: false, time_session: nil, span: nil, errors: messages.flatten.compact_blank)
      end
    end
  end
end
