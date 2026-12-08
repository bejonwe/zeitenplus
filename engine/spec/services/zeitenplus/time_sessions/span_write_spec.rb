# frozen_string_literal: true

require_relative '../../../engine_helper'

# S7.4: the write behind the web form's two extra fields. The core entry already
# exists when this runs, so every expectation is about the sidecar row and the
# R1 §3 rule that the entry's duration and the span cannot disagree.
RSpec.describe Zeitenplus::TimeSessions::SpanWrite do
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

  def write(session, start_time:, end_time:)
    described_class.call(time_session: session, start_time: start_time, end_time: end_time)
  end

  def clock(value)
    value.strftime('%H:%M')
  end

  it 'creates the span when the pair matches the duration' do
    session = create_session(duration: 90)

    span = write(session, start_time: '14:00', end_time: '15:30')

    expect(span).to be_persisted
    expect(clock(span.start_time)).to eq('14:00')
    expect(clock(span.end_time)).to eq('15:30')
  end

  it 'updates an existing span in place' do
    session = create_session(duration: 90)
    first = write(session, start_time: '09:00', end_time: '10:30')

    second = write(session, start_time: '14:00', end_time: '15:30')

    expect(second.id).to eq(first.id)
    expect(Zeitenplus::TimeSessionSpan.where(time_session_id: session.id).count).to eq(1)
    expect(clock(second.reload.end_time)).to eq('15:30')
  end

  it 'keeps the start and derives the end when the entry duration differs' do
    session = create_session(duration: 60)

    span = write(session, start_time: '14:00', end_time: '15:30')

    expect(clock(span.start_time)).to eq('14:00')
    expect(clock(span.end_time)).to eq('15:00')
    expect(span.duration_minutes).to eq(60)
  end

  it 'changes nothing when either time is blank' do
    session = create_session
    existing = write(session, start_time: '09:00', end_time: '10:30')

    expect(write(session, start_time: '', end_time: '15:30')).to be_nil
    expect(write(session, start_time: '14:00', end_time: '')).to be_nil

    expect(clock(existing.reload.start_time)).to eq('09:00')
  end

  it 'changes nothing for an unparseable, equal or reversed pair' do
    session = create_session

    expect(write(session, start_time: '25:00', end_time: '26:00')).to be_nil
    expect(write(session, start_time: '14:00', end_time: '14:00')).to be_nil
    expect(write(session, start_time: '15:30', end_time: '14:00')).to be_nil
    expect(Zeitenplus::TimeSessionSpan.where(time_session_id: session.id)).to be_empty
  end

  it 'drops a span whose derived end would cross midnight' do
    session = create_session(duration: 120)
    write(session, start_time: '09:00', end_time: '11:00')

    expect(write(session, start_time: '23:30', end_time: '23:59')).to be_nil
    expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
  end

  it 'destroys an existing span when clear: true and both times are blank, leaving it alone when clear: false' do
    session = create_session(duration: 90)
    write(session, start_time: '09:00', end_time: '10:30')

    expect(described_class.call(time_session: session, start_time: '', end_time: '', clear: false)).to be_nil
    expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_present

    expect(described_class.call(time_session: session, start_time: '', end_time: '', clear: true)).to be_nil
    expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
  end
end
