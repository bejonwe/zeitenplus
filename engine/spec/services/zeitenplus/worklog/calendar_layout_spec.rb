# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe Zeitenplus::Worklog::CalendarLayout do
  let(:monday) { Date.new(2026, 11, 30) }
  let(:tuesday) { Date.new(2026, 12, 1) }
  let(:days) { [monday, tuesday] }
  let(:stub_session_class) { Struct.new(:id) }

  def build_entry(id:, date: monday, start_minutes: nil, end_minutes: nil, duration_minutes: 60)
    start_time = start_minutes ? format('%<hour>02d:%<min>02d', hour: start_minutes / 60, min: start_minutes % 60) : nil
    end_time = end_minutes ? format('%<hour>02d:%<min>02d', hour: end_minutes / 60, min: end_minutes % 60) : nil

    Zeitenplus::Worklog::Query::Entry.new(
      session: stub_session_class.new(id),
      date: date,
      duration_minutes: duration_minutes,
      start_time: start_time,
      end_time: end_time,
      start_minutes: start_minutes,
      end_minutes: end_minutes,
      project: nil,
      subject: nil,
      subject_linkable: false,
      first_tag: nil,
      extra_tags_count: 0,
      all_tags: [],
      billed: false
    )
  end

  def build_result(entries_by_day:, today: monday)
    day_totals = days.index_with { |day| (entries_by_day[day] || []).sum(&:duration_minutes) }
    entries = days.flat_map { |day| entries_by_day[day] || [] }

    Zeitenplus::Worklog::Query::Result.new(
      view: 'calendar',
      range: 'workweek',
      anchor_date: monday,
      today: today,
      days: days,
      range_start: days.first,
      range_end: days.last,
      sort: 'desc',
      default_sort: 'desc',
      total_minutes: day_totals.values.sum,
      day_totals: day_totals,
      entries: entries,
      entries_by_day: days.index_with { |day| entries_by_day[day] || [] },
      weekend_minutes: 0
    )
  end

  def call_layout(entries_by_day:, today: monday, px_per_hour: described_class::PX_PER_HOUR)
    result = build_result(entries_by_day: entries_by_day, today: today)
    described_class.call(result: result, px_per_hour: px_per_hour)
  end

  describe 'defaults, unscheduled entries and pure-Ruby execution' do
    it 'uses default 8..18 bounds and performs zero database queries' do
      grid = nil
      queries = capture_sql { grid = call_layout(entries_by_day: {}) }

      expect(queries).to be_empty
      expect(grid.start_hour).to eq(8)
      expect(grid.end_hour).to eq(18)
      expect(grid.px_per_hour).to eq(60)
      expect(grid.total_height_px).to eq(600)
      expect(grid.hours).to eq((8..17).to_a)
      expect(grid.has_unscheduled).to be(false)
      expect(grid.columns.map(&:date)).to eq([monday, tuesday])
      expect(grid.columns.map(&:is_today)).to eq([true, false])
    end

    it 'separates unscheduled and malformed-span entries into column.unscheduled' do
      unscheduled = build_entry(id: 'u1', date: monday, duration_minutes: 45)
      malformed = build_entry(id: 'u2', date: monday, start_minutes: 600, end_minutes: 600, duration_minutes: 15)
      timed = build_entry(id: 't1', date: tuesday, start_minutes: 540, end_minutes: 600, duration_minutes: 60)

      grid = call_layout(entries_by_day: { monday => [unscheduled, malformed], tuesday => [timed] })

      expect(grid.has_unscheduled).to be(true)
      expect(grid.columns[0].blocks).to be_empty
      expect(grid.columns[0].unscheduled).to eq([unscheduled, malformed])
      expect(grid.columns[0].total_minutes).to eq(60)
      expect(grid.columns[1].blocks.size).to eq(1)
      expect(grid.columns[1].unscheduled).to be_empty
    end
  end

  describe 'hour auto-expansion and pixel geometry' do
    it 'expands start_hour earlier and end_hour only past exact 18:00' do
      early = build_entry(id: 'e1', start_minutes: (6 * 60) + 15, end_minutes: 8 * 60)
      exact_end = build_entry(id: 'e2', date: tuesday, start_minutes: 17 * 60, end_minutes: 18 * 60)

      grid = call_layout(entries_by_day: { monday => [early], tuesday => [exact_end] })
      expect(grid.start_hour).to eq(6)
      expect(grid.end_hour).to eq(18)
      expect(grid.total_height_px).to eq(12 * 60)

      past_eighteen = build_entry(id: 'e3', date: tuesday, start_minutes: (17 * 60) + 30, end_minutes: (18 * 60) + 5)
      expanded = call_layout(entries_by_day: { tuesday => [past_eighteen] })
      expect(expanded.start_hour).to eq(8)
      expect(expanded.end_hour).to eq(19)
    end

    it 'supports late-night entries up to 24 and custom px_per_hour' do
      late = build_entry(id: 'late', start_minutes: (22 * 60) + 30, end_minutes: (23 * 60) + 59)

      grid = call_layout(entries_by_day: { monday => [late] }, px_per_hour: 80)

      expect(grid.end_hour).to eq(24)
      expect(grid.total_height_px).to eq(16 * 80)

      block = grid.columns[0].blocks.first
      expect(block.top_px).to eq((((22 * 60) + 30 - (8 * 60)) * 80 / 60.0).round)
      expect(block.height_px).to eq((89 * 80 / 60.0).round)
    end

    it 'clamps minimum block height and assigns density buckets' do
      tiny = build_entry(id: 'a1', start_minutes: 9 * 60, end_minutes: (9 * 60) + 10)
      thirty = build_entry(id: 'a2', start_minutes: 10 * 60, end_minutes: (10 * 60) + 30)
      thirty_seven = build_entry(id: 'a3', start_minutes: 11 * 60, end_minutes: (11 * 60) + 37)
      thirty_eight = build_entry(id: 'a4', start_minutes: 12 * 60, end_minutes: (12 * 60) + 38)
      sixty = build_entry(id: 'a5', start_minutes: 13 * 60, end_minutes: 14 * 60)
      sixty_one = build_entry(id: 'a6', start_minutes: 15 * 60, end_minutes: (16 * 60) + 1)

      grid = call_layout(entries_by_day: { monday => [tiny, thirty, thirty_seven, thirty_eight, sixty, sixty_one] })
      blocks = grid.columns[0].blocks

      expect(blocks[0].height_px).to eq(described_class::MIN_BLOCK_HEIGHT_PX)
      expect(blocks.map(&:density)).to eq(%i[compact compact compact medium medium full])
    end

    it 'picks density from the rendered block height, not the booked minutes' do
      thirty = build_entry(id: 'a7', start_minutes: 10 * 60, end_minutes: (10 * 60) + 30)
      forty_six = build_entry(id: 'a8', start_minutes: 11 * 60, end_minutes: (11 * 60) + 46)

      grid = call_layout(entries_by_day: { monday => [thirty, forty_six] }, px_per_hour: 80)
      blocks = grid.columns[0].blocks

      expect(blocks.map(&:height_px)).to eq([40, 61])
      expect(blocks.map(&:density)).to eq(%i[medium full])
    end
  end

  describe 'interval-graph packing and col_span expansion' do
    it 'treats boundary-touching entries as non-overlapping separate clusters' do
      first = build_entry(id: 'b1', start_minutes: 9 * 60, end_minutes: 10 * 60)
      second = build_entry(id: 'b2', start_minutes: 10 * 60, end_minutes: 11 * 60)

      grid = call_layout(entries_by_day: { monday => [first, second] })
      blocks = grid.columns[0].blocks

      expect(blocks.map(&:column_count)).to eq([1, 1])
      expect(blocks.map(&:width_pct)).to eq([100.0, 100.0])
      expect(blocks.map(&:overlapping)).to eq([false, false])
    end

    it 'places overlapping entries side by side and sorts same-start longer first' do
      shorter = build_entry(id: 's1', start_minutes: 9 * 60, end_minutes: 10 * 60)
      longer = build_entry(id: 's2', start_minutes: 9 * 60, end_minutes: 11 * 60)

      grid = call_layout(entries_by_day: { monday => [shorter, longer] })
      blocks = grid.columns[0].blocks

      expect(blocks.map { |block| block.entry.session.id }).to eq(%w[s2 s1])
      expect(blocks.map(&:column)).to eq([0, 1])
      expect(blocks.map(&:column_count)).to eq([2, 2])
      expect(blocks.map(&:left_pct)).to eq([0.0, 50.0])
      expect(blocks.map(&:width_pct)).to eq([50.0, 50.0])
      expect(blocks.map(&:overlapping)).to eq([true, true])
    end

    it 'reuses freed columns and expands col_span into empty right columns without 2D overlap' do
      # Cluster:
      # A: 09:00-12:00 -> col 0
      # B: 09:30-10:30 -> col 1 (can expand into col 2 because D starts at 11:15!)
      # C: 11:00-13:00 -> reuses col 1
      # D: 11:15-12:30 -> col 2
      entry_a = build_entry(id: 'A', start_minutes: 9 * 60, end_minutes: 12 * 60)
      entry_b = build_entry(id: 'B', start_minutes: (9 * 60) + 30, end_minutes: (10 * 60) + 30)
      entry_c = build_entry(id: 'C', start_minutes: 11 * 60, end_minutes: 13 * 60)
      entry_d = build_entry(id: 'D', start_minutes: (11 * 60) + 15, end_minutes: (12 * 60) + 30)

      grid = call_layout(entries_by_day: { monday => [entry_a, entry_b, entry_c, entry_d] })
      blocks_by_id = grid.columns[0].blocks.index_by { |block| block.entry.session.id }

      expect(blocks_by_id['A'].column).to eq(0)
      expect(blocks_by_id['A'].column_count).to eq(3)
      expect(blocks_by_id['A'].col_span).to eq(1)

      expect(blocks_by_id['B'].column).to eq(1)
      expect(blocks_by_id['B'].col_span).to eq(2)
      expect(blocks_by_id['B'].left_pct).to eq(33.3333)
      expect(blocks_by_id['B'].width_pct).to eq(66.6667)

      expect(blocks_by_id['C'].column).to eq(1)
      expect(blocks_by_id['C'].col_span).to eq(1)

      expect(blocks_by_id['D'].column).to eq(2)
      expect(blocks_by_id['D'].col_span).to eq(1)

      # Verify 2D non-overlap across every pair of placed blocks in the day column.
      blocks = grid.columns[0].blocks
      blocks.combination(2).each do |first, second|
        time_overlaps = first.entry.start_minutes < second.entry.end_minutes &&
                        second.entry.start_minutes < first.entry.end_minutes
        col_overlaps = first.column < (second.column + second.col_span) &&
                       second.column < (first.column + first.col_span)
        expect(time_overlaps && col_overlaps).to be(false)
      end
    end
  end
end
