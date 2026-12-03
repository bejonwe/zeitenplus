# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The one booking rule of the plus surfaces (S7.2, R1 §3–4): create through
    # POST /api/plus/v1/tickets/:ticket_id/time_sessions and MCP+
    # create_time_session_plus, and the start/end half of the update rule
    # (LalabasePlus::TimeSessions::Amendment).
    #
    # The core rule stays the core's: duration formats, the billing day and the
    # write through Actors::SaveTimeSession are reached by calling
    # ::TimeSessions::Booking, not by copying it. This object adds only the
    # sidecar span:
    #
    #   * start and end given  -> duration = end - start (wall clock, R1 §3).
    #     A separately supplied duration must match (duration_mismatch).
    #   * start only           -> end = start + duration; without a duration the
    #     request is incomplete (incomplete_time_range).
    #   * end only             -> incomplete (the start cannot be derived).
    #   * neither              -> the core rule, duration required.
    #
    # A span whose derived end reaches midnight is not written (the S7.1 rule:
    # work past midnight is two entries, never one wrapped span). The entry keeps
    # its duration, exactly as the core write-interception callback drops it.
    #
    # The span and the tag list are written INSIDE the same transaction as the
    # session, so a failed span or tag write leaves neither behind.
    #
    # Overlap is a warning, not a refusal (R1 §4): after a successful write the
    # outcome carries one entry per other entry of the same creator on the same
    # day whose span overlaps. Booking still succeeds.
    class Booking
      # Why parse turns a booking away. The core codes come first so a caller can
      # label them with the core texts; the rest are this rule's own.
      REFUSALS = (::TimeSessions::Booking::REFUSALS +
                  %i[duration_mismatch end_not_after_start incomplete_time_range time_invalid tag_invalid]).freeze

      # A sentinel for an absent tags key: absent leaves an update's tags alone,
      # an empty list clears them.
      TAGS_ABSENT = Object.new.freeze

      Outcome = Struct.new(:session, :refusal, :errors, :warnings, :message, keyword_init: true) do
        def success?
          refusal.nil?
        end
      end

      CLOCK = /\A(\d{1,2}):(\d{2})\z/
      WHOLE_MINUTES = /\A\s*[+-]?\d+\s*\z/

      attr_reader :refusal, :refusal_details, :duration_minutes, :tags

      # keywords mirror the core parse plus the span inputs; `tags` is the raw
      # list (or absent) and is only validated here, never written by parse.
      def self.parse(actor:, start_time: nil, end_time: nil, tags: TAGS_ABSENT,
                     fallback_duration_minutes: nil, **core)
        new(actor: actor, start_time: start_time, end_time: end_time, tags: tags,
            fallback_duration_minutes: fallback_duration_minutes, **core)
      end

      def initialize(actor:, start_time: nil, end_time: nil, tags: TAGS_ABSENT,
                     fallback_duration_minutes: nil, duration_string: nil, duration_minutes: nil,
                     occurred_on: nil, description: nil, customer_description: nil)
        @actor = actor
        @start_raw = start_time
        @end_raw = end_time
        @tags_input = tags
        @tags_given = !tags.equal?(TAGS_ABSENT)
        @fallback_duration_minutes = fallback_duration_minutes
        @duration_string = duration_string
        @duration_minutes_input = duration_minutes
        @occurred_on = occurred_on
        @description = description
        @customer_description = customer_description
        @refusal_details = {}
        @refusal = evaluate
      end

      def refused?
        !@refusal.nil?
      end

      # {start_time:, end_time:} with wall-clock Time values, or nil when the
      # booking has no representable span.
      attr_reader :time_span

      # The refusal in the request's language, never echoing a caller value.
      def message
        case refusal
        when *::TimeSessions::Booking::REFUSALS
          I18n.t("services.time_session_booking.#{refusal}")
        when :duration_mismatch
          I18n.t('lalabase_plus.time_sessions.duration_mismatch')
        when :end_not_after_start
          I18n.t('lalabase_plus.time_sessions.end_not_after_start')
        when :incomplete_time_range
          I18n.t('lalabase_plus.time_sessions.incomplete_time_range')
        when :time_invalid
          I18n.t('lalabase_plus.time_sessions.time_invalid')
        when :tag_invalid
          I18n.t("lalabase_plus.time_sessions.tag_invalid.#{refusal_details[:problem]}",
                 max: Tag::MAX_NAME_LENGTH)
        end
      end

      # The unsaved booking on `ticket`, already carrying its duration. The core
      # rule built it, so the billing day and the duration format remain core's.
      def build(ticket:)
        raise ArgumentError, "refused booking: #{@refusal}" if refused?

        @core_booking.build(ticket: ticket)
      end

      # Saves the session through Actors::SaveTimeSession, then the span and the
      # tag list, all in ONE transaction. An unexpected actor failure keeps the
      # core result code; a model validation stays :validation_failed.
      def save(session, attributes: {})
        outcome = nil

        TimeSession.transaction do
          result = ::Actors::SaveTimeSession.call(
            time_session: session, attributes: attributes,
            group_change: { requested: false, group: nil }, current_user: @actor
          )

          if result.success?
            write_span(result.resource)
            write_tags(result.resource)
            outcome = Outcome.new(session: result.resource, warnings: overlap_warnings(result.resource))
          else
            outcome = Outcome.new(refusal: result.code, errors: Array(result.errors))
            raise ActiveRecord::Rollback
          end
        end

        outcome
      end

      private

      def evaluate
        return :tag_invalid if tags_refused?

        @start_time, start_invalid = clock(@start_raw)
        @end_time, end_invalid = clock(@end_raw)
        return :time_invalid if start_invalid || end_invalid

        if @start_time.nil? && @end_time.nil?
          build_core_booking(times: false)
          return @core_booking.refusal
        end

        duration_refusal = read_supplied_duration
        return duration_refusal if duration_refusal

        return :end_not_after_start if @start_time && @end_time && @end_time <= @start_time

        span_refusal = assign_span
        return span_refusal if span_refusal

        build_core_booking(times: true)
        @core_booking.refusal
      end

      # Both duration forms at once stay the core refusal. A supplied duration is
      # read through the core model's own format rules, so "1:30", "90" and "1.5"
      # mean here what they mean in the form.
      def read_supplied_duration
        string_given = present?(@duration_string)
        minutes_given = present?(@duration_minutes_input)
        return :both_durations if string_given && minutes_given

        @supplied_minutes =
          if string_given
            minutes_from_string(@duration_string)
          elsif minutes_given
            if @duration_minutes_input.is_a?(Integer) || @duration_minutes_input.to_s.match?(WHOLE_MINUTES)
              @duration_minutes_input.to_i
            else
              :invalid
            end
          end
        :duration_minutes_invalid if @supplied_minutes == :invalid
      end

      # The span and the resulting duration of a booking that has times.
      def assign_span
        if @start_time && @end_time
          derived = minutes_between(@start_time, @end_time)
          return refuse(:duration_mismatch) if @supplied_minutes && @supplied_minutes != derived

          @duration_minutes = derived
          @time_span = { start_time: @start_time, end_time: @end_time }
        elsif @start_time
          total = @supplied_minutes || @fallback_duration_minutes
          return refuse(:incomplete_time_range) if total.nil?

          @duration_minutes = total.to_i
          derived_end = @start_time + (@duration_minutes * 60)
          # A span that ends at or after midnight cannot be a wall-clock end.
          @time_span = if derived_end.to_date > @start_time.to_date
                         nil
                       else
                         { start_time: @start_time, end_time: derived_end }
                       end
        else
          return refuse(:incomplete_time_range)
        end
        nil
      end

      def build_core_booking(times:)
        args = {
          actor: @actor, occurred_on: @occurred_on, description: @description,
          customer_description: @customer_description
        }
        if times
          args[:duration_minutes] = @duration_minutes
        else
          args[:duration_string] = @duration_string
          args[:duration_minutes] = @duration_minutes_input
        end
        @core_booking = ::TimeSessions::Booking.parse(**args)
      end

      # The model owns duration-string parsing and its format error. A throwaway
      # entry lets this rule ask it instead of copying the three formats.
      def minutes_from_string(value)
        probe = ActsAsTenant.without_tenant { ::TimeSession.new }
        probe.duration_string = value
        probe.send(:parse_duration_string)
        probe.send(:validate_duration_format)
        return :invalid if probe.errors[:duration_string].any?

        probe.duration
      end

      # nil for absent, [Time, invalid] otherwise. Times of a day are wall-clock
      # only, so the value carries a fixed date and no zone.
      def clock(raw)
        return [nil, false] if raw.nil? || (raw.is_a?(String) && raw.strip.empty?)

        return [Time.utc(2000, 1, 1, raw.hour, raw.min), false] if raw.is_a?(Time) || raw.is_a?(DateTime) || raw.is_a?(ActiveSupport::TimeWithZone)

        match = raw.to_s.strip.match(CLOCK)
        return [nil, true] if match.nil?

        hour = match[1].to_i
        minute = match[2].to_i
        return [nil, true] if hour > 23 || minute > 59

        [Time.utc(2000, 1, 1, hour, minute), false]
      end

      def minutes_between(start_time, end_time)
        ((end_time.seconds_since_midnight - start_time.seconds_since_midnight) / 60).to_i
      end

      def tags_refused?
        return false unless @tags_given
        return false if @tags_input.nil?

        return refuse(:tag_invalid, problem: :not_a_list) unless @tags_input.is_a?(Array) && @tags_input.all?(String)

        @tags = @tags_input.map { |name| Tag.normalize_name(name) }.reject(&:blank?).uniq
        problem = @tags.filter_map { |name| Tag.name_problem(name) }.first
        return false if problem.nil?

        refuse(:tag_invalid, problem: problem)
      end

      def write_span(session)
        return if @time_span.nil?

        span = LalabasePlus::TimeSessionSpan.find_or_initialize_by(time_session_id: session.id)
        span.start_time = @time_span[:start_time]
        span.end_time = @time_span[:end_time]
        span.save!
      end

      def write_tags(session)
        return unless @tags_given

        session.tag_list = @tags
        session.tags.reset
      end

      # Other entries of the same creator, organisation and billing day whose
      # span overlaps the one just written.
      def overlap_warnings(session)
        span = LalabasePlus::TimeSessionSpan.find_by(time_session_id: session.id)
        return [] if span.nil?

        day = session.occurred_on.beginning_of_day..session.occurred_on.end_of_day
        ids = LalabasePlus::TimeSessionSpan
              .joins('INNER JOIN time_sessions ON time_sessions.id = plus_time_session_spans.time_session_id')
              .where(time_sessions: { creator_id: session.creator_id,
                                      organisation_id: session.organisation_id,
                                      occurred_on: day, deleted_at: nil })
              .where.not(plus_time_session_spans: { time_session_id: session.id })
              .where('plus_time_session_spans.start_time < ? AND plus_time_session_spans.end_time > ?',
                     span.end_time, span.start_time)
              .order(:time_session_id)
              .pluck(:time_session_id)

        ids.map { |id| { code: 'overlaps_existing', time_session_id: id } }
      end

      def present?(value)
        !value.nil? && !(value.is_a?(String) && value.strip.empty?)
      end

      def refuse(code, **details)
        @refusal_details = details
        code
      end
    end
  end
end
