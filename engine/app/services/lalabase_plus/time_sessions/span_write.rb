# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # Writes the sidecar span after the core web form saved its time entry
    # (Tier A hook, plus/UPSTREAM_SYNC.md and plan step S7.4).
    #
    # The values arrive from the enhancement as `plus[start_time]` /
    # `plus[end_time]`, separate from `time_session[...]`, so the core's strong
    # parameters stay untouched. Both must be valid "HH:MM" strings and the end
    # must be after the start; otherwise nothing is written and the core save
    # stands.
    #
    # When the pair and the entry's duration disagree, the duration wins: the
    # start is kept and the end moves to start + duration (R1 §3, "changing
    # duration on an entry that has start/end keeps start"). A start whose
    # derived end would cross midnight cannot be represented as a `time` and is
    # dropped, as R1 §3 prescribes for work past midnight (two entries, not one
    # wrapped span).
    class SpanWrite
      CLOCK = /\A(\d{1,2}):(\d{2})\z/

      def self.call(time_session:, start_time:, end_time:)
        new(time_session: time_session, start_time: start_time, end_time: end_time).call
      end

      def initialize(time_session:, start_time:, end_time:)
        @time_session = time_session
        @start_time = start_time
        @end_time = end_time
      end

      # The saved span, or nil when the input was not a span and nothing changed.
      def call
        start = parse(@start_time)
        finish = parse(@end_time)
        return nil if start.nil? || finish.nil? || finish <= start
        return nil unless @time_session.duration.to_i.positive?

        span = LalabasePlus::TimeSessionSpan.find_or_initialize_by(time_session_id: @time_session.id)
        span.start_time = start

        if minutes_between(start, finish) == @time_session.duration.to_i
          span.end_time = finish
        else
          derived = start + @time_session.duration.to_i.minutes
          # Compare BEFORE assigning: the `time` column keeps only the clock and
          # would normalise tomorrow's 01:30 back onto the same day.
          return drop_past_midnight(span) if derived.to_date != start.to_date

          span.end_time = derived
        end

        span.save!
        span
      rescue ActiveRecord::RecordInvalid => e
        # A refused span must never turn the core's successful save into an
        # error page. The old span (if any) stays; the log names the entry only.
        Rails.logger.warn(
          "lalabase_plus: span not saved for time_session_id=#{@time_session.id}: #{e.record.errors.full_messages.join(', ')}"
        )
        nil
      end

      private

      # "HH:MM" as a wall-clock Time on a neutral day. The database column is
      # `time without time zone`, so only the components matter.
      def parse(value)
        match = CLOCK.match(value.to_s.strip)
        return nil unless match

        hours = match[1].to_i
        minutes = match[2].to_i
        return nil if hours > 23 || minutes > 59

        Time.utc(2000, 1, 1, hours, minutes)
      end

      def minutes_between(start, finish)
        ((finish - start) / 60).to_i
      end

      def drop_past_midnight(span)
        span.destroy! if span.persisted?
        nil
      end
    end
  end
end
