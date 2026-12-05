# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe Zeitenplus::Worklog::Summary do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:colleague) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:today) { Date.new(2026, 12, 3) } # Thursday

  before do
    ActsAsTenant.current_tenant = organisation
    create_plus_time_permission(user: user, project: project, can_view_all: true)
    create_plus_time_permission(user: colleague, project: project, can_view_all: true)
  end

  after { ActsAsTenant.current_tenant = nil }

  def book(date:, duration:, creator: user, occurred_on: nil, deleted_at: nil)
    session = create_plus_time_session(
      project: project,
      creator: creator,
      duration: duration,
      occurred_on: occurred_on || date.in_time_zone.beginning_of_day
    )
    session.update_column(:deleted_at, deleted_at) if deleted_at
    session
  end

  def base_scope
    TimeSession.where(organisation_id: organisation.id, creator_id: user.id)
  end

  def card_for(cards, key)
    cards.find { |card| card.key == key }
  end

  describe 'cards, labels and deltas' do
    before do
      # Today (Thu 2026-12-03): 90m; Yesterday (Wed 2026-12-02): 60m -> +30m (+50%, :up)
      book(date: today, duration: 90)
      book(date: today - 1, duration: 60)

      # Earlier this week (Mon 2026-11-30): 30m; Tue 2026-12-01: 20m -> this_week = 90 + 60 + 30 + 20 = 200m
      book(date: Date.new(2026, 11, 30), duration: 30)

      # Previous week to date (Mon 2026-11-23..Thu 2026-11-26): 240m -> -40m (-17%, :down)
      book(date: Date.new(2026, 11, 23), duration: 100)
      book(date: Date.new(2026, 11, 26), duration: 140)
      # Later in the previous week (Fri 2026-11-27): outside the to-date span, ignored
      book(date: Date.new(2026, 11, 27), duration: 700)

      # Earlier this month (Tue 2026-12-01): 20m -> this_month = 90 + 60 + 20 = 170m
      book(date: Date.new(2026, 12, 1), duration: 20)

      # Previous month to date (2026-11-01..2026-11-03): 30 + 270 = 300m -> -130m (-43%, :down)
      # (the Nov 23/26/27/30 sessions lie after Nov 3 and are ignored)
      book(date: Date.new(2026, 11, 1), duration: 30)
      book(date: Date.new(2026, 11, 3), duration: 270)
      # Day after the same day last month (2026-11-04): ignored
      book(date: Date.new(2026, 11, 4), duration: 800)

      # Out of range (2026-10-31): ignored everywhere
      book(date: Date.new(2026, 10, 31), duration: 999)

      # Colleague session: excluded by scope
      book(date: today, duration: 500, creator: colleague)

      # Soft-deleted session: excluded by default scope
      book(date: today, duration: 400, deleted_at: Time.current)
    end

    it 'returns the three period cards in exact order with expected windows and deltas' do
      cards = described_class.call(scope: base_scope, today: today)

      expect(cards.map(&:key)).to eq(%i[today this_week this_month])

      today_card = card_for(cards, :today)
      expect(today_card.current_minutes).to eq(90)
      expect(today_card.previous_minutes).to eq(60)
      expect(today_card.delta_minutes).to eq(30)
      expect(today_card.delta_percent).to eq(50)
      expect(today_card.direction).to eq(:up)
      expect(today_card.current_label).to eq(:today)
      expect(today_card.previous_label).to eq(:yesterday)

      week_card = card_for(cards, :this_week)
      expect(week_card.current_minutes).to eq(200)
      expect(week_card.previous_minutes).to eq(240)
      expect(week_card.delta_minutes).to eq(-40)
      expect(week_card.delta_percent).to eq(-17)
      expect(week_card.direction).to eq(:down)
      expect(week_card.current_label).to eq(:this_week)
      expect(week_card.previous_label).to eq(:previous_week)

      month_card = card_for(cards, :this_month)
      expect(month_card.current_minutes).to eq(170)
      expect(month_card.previous_minutes).to eq(300)
      expect(month_card.delta_minutes).to eq(-130)
      expect(month_card.delta_percent).to eq(-43)
      expect(month_card.direction).to eq(:down)
      expect(month_card.current_label).to eq(:this_month)
      expect(month_card.previous_label).to eq(:previous_month)
    end

    it 'computes all 6 totals in a single SQL query' do
      queries = capture_sql { described_class.call(scope: base_scope, today: today) }

      expect(queries.size).to eq(1)
    end

    it 'survives an already ordered relation' do
      expect { described_class.call(scope: base_scope.order(occurred_on: :desc), today: today) }.not_to raise_error
    end
  end

  describe 'zero baselines and flat deltas' do
    it 'returns nil delta_percent when previous_minutes is zero' do
      book(date: today, duration: 45)

      cards = described_class.call(scope: base_scope, today: today)
      today_card = card_for(cards, :today)

      expect(today_card.current_minutes).to eq(45)
      expect(today_card.previous_minutes).to eq(0)
      expect(today_card.delta_minutes).to eq(45)
      expect(today_card.delta_percent).to be_nil
      expect(today_card.direction).to eq(:up)
    end

    it 'returns :flat and 0 percent when current equals positive previous' do
      book(date: today, duration: 60)
      book(date: today - 1, duration: 60)

      cards = described_class.call(scope: base_scope, today: today)
      today_card = card_for(cards, :today)

      expect(today_card.delta_minutes).to eq(0)
      expect(today_card.delta_percent).to eq(0)
      expect(today_card.direction).to eq(:flat)
    end

    it 'returns all-zero :flat cards with nil delta_percent for empty or NullRelation scopes' do
      empty_cards = described_class.call(scope: base_scope, today: today)
      null_cards = described_class.call(scope: TimeSession.none, today: today)

      [empty_cards, null_cards].each do |cards|
        expect(cards.map(&:key)).to eq(%i[today this_week this_month])
        expect(cards.map(&:current_minutes)).to eq([0, 0, 0])
        expect(cards.map(&:previous_minutes)).to eq([0, 0, 0])
        expect(cards.map(&:delta_minutes)).to eq([0, 0, 0])
        expect(cards.map(&:delta_percent)).to eq([nil, nil, nil])
        expect(cards.map(&:direction)).to eq(%i[flat flat flat])
      end
    end
  end

  describe 'time zone and calendar boundaries' do
    it 'uses half-open bounds in Time.zone for occurred_on' do
      Time.use_zone('Europe/Berlin') do
        # 2026-12-02 23:30 UTC == 2026-12-03 00:30 CET -> belongs to 2026-12-03 (today)
        book(date: today, duration: 50, occurred_on: Time.utc(2026, 12, 2, 23, 30))
        # 2026-12-03 23:00 UTC == 2026-12-04 00:00 CET -> belongs to tomorrow, excluded from today
        book(date: today + 1, duration: 70, occurred_on: Time.utc(2026, 12, 3, 23, 0))

        cards = described_class.call(scope: base_scope, today: today)
        today_card = card_for(cards, :today)

        expect(today_card.current_minutes).to eq(50)
        expect(today_card.previous_minutes).to eq(0)
      end
    end

    it 'handles leap-year February and year-boundary months accurately' do
      leap_march = Date.new(2024, 3, 31)
      book(date: Date.new(2024, 2, 29), duration: 40)
      book(date: Date.new(2024, 2, 1), duration: 20)
      book(date: Date.new(2024, 1, 31), duration: 99)

      # Mar 31 compares with Feb 1..Feb 29 (prev_month clamps to the last day)
      leap_cards = described_class.call(scope: base_scope, today: leap_march)
      expect(card_for(leap_cards, :this_month).previous_minutes).to eq(60)

      jan_day = Date.new(2026, 1, 10)
      book(date: Date.new(2025, 12, 31), duration: 75)
      book(date: Date.new(2025, 12, 10), duration: 50)
      book(date: Date.new(2025, 12, 1), duration: 25)

      # Jan 10 compares with Dec 1..Dec 10 of the previous year
      jan_cards = described_class.call(scope: base_scope, today: jan_day)
      expect(card_for(jan_cards, :this_month).previous_minutes).to eq(75)
    end

    it 'compares period-to-date with the same span of the previous period' do
      early_month = Date.new(2026, 12, 3) # Thursday
      book(date: early_month, duration: 8 * 60)
      book(date: Date.new(2026, 11, 2), duration: 7 * 60)
      # Later in November: part of the full month, not of the Nov 1..3 span
      book(date: Date.new(2026, 11, 20), duration: 20 * 60)
      book(date: Date.new(2026, 11, 24), duration: 20 * 60)

      cards = described_class.call(scope: base_scope, today: early_month)
      month_card = card_for(cards, :this_month)

      expect(month_card.current_minutes).to eq(8 * 60)
      expect(month_card.previous_minutes).to eq(7 * 60)
      expect(month_card.direction).to eq(:up)
    end

    it 'defaults today to Time.zone.today and coerces Time arguments via to_date' do
      Time.use_zone('UTC') do
        book(date: Time.zone.today, duration: 35)

        cards = described_class.call(scope: base_scope)
        expect(card_for(cards, :today).current_minutes).to eq(35)

        time_cards = described_class.call(scope: base_scope, today: Time.zone.local(2026, 12, 3, 18, 45))
        expect(card_for(time_cards, :today).current_minutes).to eq(0)
      end
    end
  end
end
