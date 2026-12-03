# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the plus booking rule (S7.2, R1 §3–4). REST and MCP+ both
# book through this object, so the derive/check rules, the refusal codes, the
# wall-clock DST decision and the overlap warning are pinned here; the request
# specs only prove the surfaces call it.
RSpec.describe LalabasePlus::TimeSessions::Booking do
  let(:actor) { create(:user, timezone: 'Europe/Zurich') }

  def parse(**attributes)
    described_class.parse(actor: actor, **attributes)
  end

  describe 'duration from start and end' do
    it 'derives the wall-clock minutes and keeps the span' do
      booking = parse(start_time: '14:00', end_time: '15:30')

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(90)
      expect(booking.time_span[:start_time].strftime('%H:%M')).to eq('14:00')
      expect(booking.time_span[:end_time].strftime('%H:%M')).to eq('15:30')
    end

    it 'accepts a duration that matches the span' do
      booking = parse(start_time: '14:00', end_time: '15:30', duration_minutes: 90)

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(90)
    end

    it 'accepts a matching duration string' do
      booking = parse(start_time: '14:00', end_time: '15:30', duration_string: '1:30')

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(90)
    end

    it 'refuses a duration that does not match the span' do
      booking = parse(start_time: '14:00', end_time: '15:30', duration_minutes: 60)

      expect(booking.refusal).to eq(:duration_mismatch)
      expect(booking.message).to be_present
    end

    it 'reads the DST change day as wall-clock time (Zurich 2026-03-29, 01:30-03:30 = 120)' do
      booking = parse(start_time: '01:30', end_time: '03:30', occurred_on: '2026-03-29')

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(120)
    end
  end

  describe 'refusals' do
    it 'refuses an end equal to the start' do
      expect(parse(start_time: '14:00', end_time: '14:00').refusal).to eq(:end_not_after_start)
    end

    it 'refuses an end before the start' do
      expect(parse(start_time: '15:30', end_time: '14:00').refusal).to eq(:end_not_after_start)
    end

    it 'refuses a start without a duration and without an end' do
      expect(parse(start_time: '14:00').refusal).to eq(:incomplete_time_range)
    end

    it 'refuses an end without a start' do
      expect(parse(end_time: '15:30', duration_minutes: 60).refusal).to eq(:incomplete_time_range)
    end

    it 'refuses no times and no duration with the core code' do
      expect(parse.refusal).to eq(:duration_missing)
    end

    it 'refuses a clock value that is not HH:MM' do
      expect(parse(start_time: 'noon', end_time: '15:30').refusal).to eq(:time_invalid)
      expect(parse(start_time: '14:75', end_time: '15:30').refusal).to eq(:time_invalid)
    end

    it 'refuses both duration forms at once' do
      expect(parse(duration_string: '1:30', duration_minutes: 90).refusal).to eq(:both_durations)
    end

    it 'refuses a tag name with a comma before anything is written' do
      booking = parse(duration_minutes: 60, tags: ['kst acme, movement'])

      expect(booking.refusal).to eq(:tag_invalid)
      expect(booking.refusal_details[:problem]).to eq(:separator)
    end

    it 'refuses tags that are not a list' do
      expect(parse(duration_minutes: 60, tags: 'kst acme').refusal).to eq(:tag_invalid)
    end
  end

  describe 'start plus duration' do
    it 'derives the end' do
      booking = parse(start_time: '14:00', duration_minutes: 90)

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(90)
      expect(booking.time_span[:end_time].strftime('%H:%M')).to eq('15:30')
    end

    it 'does not write a span whose derived end reaches midnight' do
      booking = parse(start_time: '23:30', duration_minutes: 60)

      expect(booking).not_to be_refused
      expect(booking.duration_minutes).to eq(60)
      expect(booking.time_span).to be_nil
    end
  end

  describe 'normalisation' do
    it 'normalises tag names like Taggable' do
      booking = parse(duration_minutes: 60, tags: [' KST ACME ', 'kst acme', ''])

      expect(booking).not_to be_refused
      expect(booking.tags).to eq(['kst acme'])
    end
  end
end
