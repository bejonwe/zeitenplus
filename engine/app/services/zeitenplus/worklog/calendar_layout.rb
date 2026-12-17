# frozen_string_literal: true

module Zeitenplus
  module Worklog
    # Pure-Ruby calendar geometry calculator: partitions timed vs unscheduled entries
    # per day, auto-expands visible hours, packs overlapping intervals into columns,
    # and expands col_span into adjacent empty columns.
    class CalendarLayout
      DEFAULT_START_HOUR = 8
      DEFAULT_END_HOUR = 18
      PX_PER_HOUR = 60
      MIN_BLOCK_HEIGHT_PX = 20
      # The stacked (medium) layout needs its time row plus one text row:
      # 2px borders + 6px padding + 13.2px time row + 2px gap + 14.4px text row.
      # A shorter block renders as one compact line, which still carries the
      # ticket/meeting link instead of clipping it.
      MEDIUM_MIN_HEIGHT_PX = 38
      FULL_MIN_HEIGHT_PX = 61

      Grid = Data.define(
        :start_hour,
        :end_hour,
        :px_per_hour,
        :total_height_px,
        :hours,
        :columns,
        :has_unscheduled
      )

      DayColumn = Data.define(
        :date,
        :blocks,
        :unscheduled,
        :total_minutes,
        :is_today
      )

      PlacedBlock = Data.define(
        :entry,
        :top_px,
        :height_px,
        :left_pct,
        :width_pct,
        :column,
        :column_count,
        :col_span,
        :overlapping,
        :density
      )

      def self.call(result:, px_per_hour: PX_PER_HOUR)
        new(result: result, px_per_hour: px_per_hour).call
      end

      def initialize(result:, px_per_hour: PX_PER_HOUR)
        @result = result
        @px_per_hour = px_per_hour
      end

      def call
        partitioned = @result.days.index_with do |day|
          entries = @result.entries_by_day.fetch(day, [])
          timed, unscheduled = entries.partition { |entry| timed_entry?(entry) }
          { timed: timed, unscheduled: unscheduled }
        end

        all_timed = partitioned.values.flat_map { |pair| pair[:timed] }
        start_hour, end_hour = compute_hour_bounds(all_timed)
        hours = (start_hour...end_hour).to_a
        total_height_px = (end_hour - start_hour) * @px_per_hour

        columns = @result.days.map do |day|
          pair = partitioned.fetch(day)
          blocks = layout_day(pair[:timed], start_hour)
          DayColumn.new(
            date: day,
            blocks: blocks,
            unscheduled: pair[:unscheduled],
            total_minutes: @result.day_totals.fetch(day, 0),
            is_today: day == @result.today
          )
        end

        Grid.new(
          start_hour: start_hour,
          end_hour: end_hour,
          px_per_hour: @px_per_hour,
          total_height_px: total_height_px,
          hours: hours,
          columns: columns,
          has_unscheduled: columns.any? { |column| column.unscheduled.any? }
        )
      end

      private

      def timed_entry?(entry)
        entry.start_minutes && entry.end_minutes && entry.end_minutes > entry.start_minutes
      end

      def compute_hour_bounds(all_timed)
        start_hour = ([DEFAULT_START_HOUR] + all_timed.map { |entry| entry.start_minutes / 60 }).min.clamp(0, 23)
        end_hour = ([DEFAULT_END_HOUR] + all_timed.map { |entry| (entry.end_minutes + 59) / 60 }).max.clamp(1, 24)
        end_hour = [end_hour, start_hour + 1].max.clamp(1, 24)
        [start_hour, end_hour]
      end

      def layout_day(timed_entries, start_hour)
        return [] if timed_entries.empty?

        sorted = timed_entries.sort_by do |entry|
          [entry.start_minutes, -entry.end_minutes, entry.session&.id.to_s]
        end

        clusters = partition_clusters(sorted)
        clusters.flat_map { |cluster| layout_cluster(cluster, start_hour) }
      end

      def partition_clusters(sorted_entries)
        clusters = []
        current_cluster = []
        cluster_max_end = nil

        sorted_entries.each do |entry|
          if current_cluster.empty? || entry.start_minutes >= cluster_max_end
            clusters << current_cluster unless current_cluster.empty?
            current_cluster = [entry]
            cluster_max_end = entry.end_minutes
          else
            current_cluster << entry
            cluster_max_end = [cluster_max_end, entry.end_minutes].max
          end
        end

        clusters << current_cluster unless current_cluster.empty?
        clusters
      end

      def layout_cluster(cluster, start_hour)
        col_ends = []
        placed = cluster.map do |entry|
          col_idx = col_ends.index { |col_end| col_end <= entry.start_minutes }
          if col_idx.nil?
            col_idx = col_ends.size
            col_ends << entry.end_minutes
          else
            col_ends[col_idx] = entry.end_minutes
          end
          { entry: entry, col: col_idx }
        end

        column_count = col_ends.size
        placed.map { |item| build_placed_block(item, placed, column_count, start_hour) }
      end

      def build_placed_block(item, placed, column_count, start_hour)
        entry = item[:entry]
        col = item[:col]
        span = expand_col_span(entry, col, placed, column_count)
        span_minutes = entry.end_minutes - entry.start_minutes
        height_px = [(span_minutes * @px_per_hour / 60.0).round, MIN_BLOCK_HEIGHT_PX].max

        PlacedBlock.new(
          entry: entry,
          top_px: ((entry.start_minutes - (start_hour * 60)) * @px_per_hour / 60.0).round,
          height_px: height_px,
          left_pct: (col.to_f / column_count * 100.0).round(4),
          width_pct: (span.to_f / column_count * 100.0).round(4),
          column: col,
          column_count: column_count,
          col_span: span,
          overlapping: column_count > 1,
          density: density_for(height_px)
        )
      end

      def expand_col_span(entry, col, placed, column_count)
        span = 1
        while col + span < column_count
          next_col = col + span
          occupied = placed.any? do |other|
            other[:col] == next_col && overlaps?(entry, other[:entry])
          end
          break if occupied

          span += 1
        end
        span
      end

      def overlaps?(first, second)
        first.start_minutes < second.end_minutes && second.start_minutes < first.end_minutes
      end

      def density_for(height_px)
        if height_px < MEDIUM_MIN_HEIGHT_PX
          :compact
        elsif height_px < FULL_MIN_HEIGHT_PX
          :medium
        else
          :full
        end
      end
    end
  end
end
