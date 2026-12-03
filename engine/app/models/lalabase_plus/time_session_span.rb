# frozen_string_literal: true

module LalabasePlus
  # The optional start/end of a time entry (R1 §2), one row per `TimeSession`
  # whose id is also this table's primary key.
  #
  # Both values are `time without time zone`: they are wall-clock times of the
  # booking day in `occurred_on`, never instants. Two consequences that the
  # specs pin:
  #
  # * `duration_minutes` is clock arithmetic (`03:30 - 01:30 = 120`), not
  #   elapsed time: on the Zurich DST change day 01:30-03:30 is 120 minutes by
  #   the clock even though only 60 passed (R1 acceptance).
  # * An end before or equal to the start is refused; work past midnight is two
  #   entries (R1 §3), never one wrapped span.
  class TimeSessionSpan < ApplicationRecord
    self.table_name = 'plus_time_session_spans'
    self.primary_key = 'time_session_id'

    belongs_to :time_session, inverse_of: :plus_time_session_span

    validates :start_time, :end_time, presence: true
    validate :end_after_start

    # Whole minutes between the two wall-clock times.
    def duration_minutes
      return nil if start_time.blank? || end_time.blank?

      ((end_time.seconds_since_midnight - start_time.seconds_since_midnight) / 60).to_i
    end

    # Applies a changed time-entry duration to the span: the start stays, the
    # end moves to `start + duration`. A span that already ends there (for
    # example one written by the same transaction) is kept untouched.
    #
    # An end at or past midnight cannot be represented as a `time` and would
    # also contradict R1 §3, so the span is dropped and the time entry keeps
    # only its duration. The log line names the time entry ID and nothing else.
    #
    # Returns :kept, :moved or :dropped.
    def sync_end_from_duration!(minutes, logger: Rails.logger)
      target_seconds = start_time.seconds_since_midnight + (minutes.to_i * 60)

      if target_seconds >= 1.day.to_i
        logger.warn("lalabase_plus: dropped time session span for time_session_id=#{time_session_id}")
        destroy!
        :dropped
      elsif target_seconds == end_time.seconds_since_midnight
        :kept
      else
        update!(end_time: start_time.beginning_of_day + target_seconds)
        :moved
      end
    end

    private

    def end_after_start
      return if start_time.blank? || end_time.blank?
      return if end_time.seconds_since_midnight > start_time.seconds_since_midnight

      errors.add(:end_time, :must_be_after_start_time)
    end
  end
end
