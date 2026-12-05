# frozen_string_literal: true

module Zeitenplus
  module Worklog
    # Computes the three comparison KPI cards (:today, :this_week, :this_month)
    # for the worklog overview in a single PostgreSQL aggregate query.
    #
    # Week and month are period-to-date (start of period through today) and are
    # compared with the same span of the previous period, so a partly finished
    # week or month is never measured against a complete one.
    class Summary
      PeriodCard = Data.define(
        :key,
        :current_minutes,
        :previous_minutes,
        :delta_minutes,
        :delta_percent,
        :direction,
        :current_label,
        :previous_label
      )

      def self.call(scope:, today: nil)
        new(scope: scope, today: today).call
      end

      def initialize(scope:, today: nil)
        @scope = scope
        @today = (today || Time.zone.today).to_date
      end

      def call
        windows = build_windows
        totals = fetch_totals(windows)

        windows.each_with_index.map do |window, index|
          current_minutes = totals[index * 2]
          previous_minutes = totals[(index * 2) + 1]
          build_card(window: window, current_minutes: current_minutes, previous_minutes: previous_minutes)
        end
      end

      private

      def build_windows
        week_start = @today.beginning_of_week(:monday)
        month_start = @today.beginning_of_month

        [
          {
            key: :today,
            current: [@today, @today],
            previous: [@today - 1, @today - 1],
            current_label: :today,
            previous_label: :yesterday
          },
          {
            key: :this_week,
            current: [week_start, @today],
            previous: [week_start - 7, @today - 7],
            current_label: :this_week,
            previous_label: :previous_week
          },
          {
            key: :this_month,
            current: [month_start, @today],
            # Date#prev_month clamps (Mar 31 -> Feb 28/29), so the span never spills
            # into the current month.
            previous: [month_start.prev_month, @today.prev_month],
            current_label: :this_month,
            previous_label: :previous_month
          }
        ]
      end

      def fetch_totals(windows)
        ranges = windows.flat_map { |window| [window[:current], window[:previous]] }
        earliest = ranges.map(&:first).min
        latest = ranges.map(&:last).max
        expressions = ranges.map { |from_date, to_date| sum_filter_expression(from_date, to_date) }

        row = @scope.reorder(nil)
                    .where('time_sessions.occurred_on >= ? AND time_sessions.occurred_on < ?',
                           day_start(earliest), day_end_exclusive(latest))
                    .pick(*expressions)

        (row || Array.new(expressions.size, 0)).map(&:to_i)
      end

      def sum_filter_expression(from_date, to_date)
        sql = ::ActiveRecord::Base.sanitize_sql_array(
          [
            'COALESCE(SUM(time_sessions.duration) FILTER (WHERE time_sessions.occurred_on >= ? AND time_sessions.occurred_on < ?), 0)',
            day_start(from_date),
            day_end_exclusive(to_date)
          ]
        )
        Arel.sql(sql)
      end

      def build_card(window:, current_minutes:, previous_minutes:)
        delta_minutes = current_minutes - previous_minutes
        delta_percent = previous_minutes.positive? ? ((delta_minutes.to_f / previous_minutes) * 100).round : nil
        direction = if delta_minutes.positive?
                      :up
                    elsif delta_minutes.negative?
                      :down
                    else
                      :flat
                    end

        PeriodCard.new(
          key: window[:key],
          current_minutes: current_minutes,
          previous_minutes: previous_minutes,
          delta_minutes: delta_minutes,
          delta_percent: delta_percent,
          direction: direction,
          current_label: window[:current_label],
          previous_label: window[:previous_label]
        )
      end

      def day_start(date)
        date.in_time_zone.beginning_of_day
      end

      def day_end_exclusive(date)
        (date + 1).in_time_zone.beginning_of_day
      end
    end
  end
end
