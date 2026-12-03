# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::TimeSessionSpan, type: :model do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, timezone: 'Europe/Zurich') }
  let(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, active: true)
    end
    ActsAsTenant.current_tenant = organisation
  end

  after { ActsAsTenant.current_tenant = nil }

  def create_session(duration: 90)
    create(:time_session, project: project, organisation: organisation, creator: user,
                          duration: duration, occurred_on: Date.new(2026, 4, 1).in_time_zone)
  end

  def create_span(session, start_time:, end_time:)
    described_class.create!(time_session_id: session.id, start_time: start_time, end_time: end_time)
  end

  def clock(value)
    value.strftime('%H:%M')
  end

  describe 'association' do
    it 'is the inverse of the time session and uses its id as primary key' do
      session = create_session
      span = create_span(session, start_time: '14:00', end_time: '15:30')

      expect(described_class.primary_key).to eq('time_session_id')
      expect(span.time_session).to eq(session)
      expect(session.reload.plus_time_session_span).to eq(span)
    end
  end

  describe 'validations' do
    it 'accepts an end after the start' do
      span = described_class.new(time_session_id: create_session.id,
                                 start_time: '14:00', end_time: '15:30')

      expect(span).to be_valid
    end

    it 'refuses an end equal to the start' do
      span = described_class.new(time_session_id: create_session.id,
                                 start_time: '14:00', end_time: '14:00')

      expect(span).not_to be_valid
      expect(span.errors[:end_time]).to include('muss nach der Startzeit liegen')
    end

    it 'refuses an end before the start' do
      span = described_class.new(time_session_id: create_session.id,
                                 start_time: '15:30', end_time: '14:00')

      expect(span).not_to be_valid
      expect(span.errors[:end_time]).to include('muss nach der Startzeit liegen')
    end

    it 'requires both times' do
      span = described_class.new(time_session_id: create_session.id)

      expect(span).not_to be_valid
      expect(span.errors[:start_time]).to be_present
      expect(span.errors[:end_time]).to be_present
    end
  end

  describe '#duration_minutes' do
    it 'is the wall-clock difference in whole minutes' do
      span = create_span(create_session, start_time: '14:00', end_time: '15:30')

      expect(span.duration_minutes).to eq(90)
    end
  end

  describe '#sync_end_from_duration!' do
    it 'keeps the start and moves the end' do
      span = create_span(create_session, start_time: '14:00', end_time: '15:30')

      expect(span.sync_end_from_duration!(120)).to eq(:moved)
      expect(clock(span.reload.start_time)).to eq('14:00')
      expect(clock(span.end_time)).to eq('16:00')
    end

    it 'keeps a span that already ends at start plus duration' do
      span = create_span(create_session, start_time: '14:00', end_time: '16:00')

      expect(span.sync_end_from_duration!(120)).to eq(:kept)
      expect(clock(span.reload.end_time)).to eq('16:00')
    end

    it 'drops a span whose new end reaches midnight' do
      span = create_span(create_session, start_time: '23:00', end_time: '23:30')
      allow(Rails.logger).to receive(:warn)

      expect(span.sync_end_from_duration!(60)).to eq(:dropped)
      expect(described_class.where(time_session_id: span.time_session_id)).to be_empty
      expect(Rails.logger).to have_received(:warn)
        .with("lalabase_plus: dropped time session span for time_session_id=#{span.time_session_id}")
    end
  end
end
