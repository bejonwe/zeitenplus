# frozen_string_literal: true

require_relative '../../engine_helper'

# R1 §3 sidecar rules, checked through the Tier A hook that intercepts every
# `TimeSession#save` (web actor, core REST/MCP booking and billing writes).
RSpec.describe LalabasePlus::TimeSessionSpanCallbacks, type: :model do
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

  def create_session(duration: 90, occurred_on: Date.new(2026, 4, 1))
    create(:time_session, project: project, organisation: organisation, creator: user,
                          duration: duration, occurred_on: occurred_on.in_time_zone)
  end

  def create_span(session, start_time:, end_time:)
    LalabasePlus::TimeSessionSpan.create!(
      time_session_id: session.id, start_time: start_time, end_time: end_time
    )
  end

  def update_duration(session, minutes)
    result = Actors::SaveTimeSession.call(
      time_session: session,
      attributes: { duration: minutes },
      group_change: { requested: false, group: nil },
      current_user: user
    )
    expect(result).to be_success
    session
  end

  def clock(value)
    value.strftime('%H:%M')
  end

  it 'is installed into the core model' do
    expect(TimeSession).to include(described_class)
    expect(TimeSession.send(:_save_callbacks).map(&:filter)).to include(:plus_sync_time_session_span)
  end

  it 'keeps the start and moves the end when the duration changes through the actor' do
    session = create_session(duration: 90)
    span = create_span(session, start_time: '14:00', end_time: '15:30')

    update_duration(session, 120)

    expect(clock(span.reload.start_time)).to eq('14:00')
    expect(clock(span.end_time)).to eq('16:00')
    expect(span.duration_minutes).to eq(120)
  end

  it 'moves the end to start plus duration in wall-clock minutes on the Zurich DST day' do
    zurich = ActiveSupport::TimeZone['Europe/Zurich']
    session = create_session(duration: 120, occurred_on: zurich.parse('2026-03-29 00:00'))
    span = create_span(session, start_time: '01:30', end_time: '03:30')

    # 01:30 to 03:30 on the DST change day is 120 minutes by the clock, not 60
    # elapsed minutes: a span is a wall-clock range of the booking day (R1 §2).
    expect(span.duration_minutes).to eq(120)
    expect(session.reload.occurred_on.in_time_zone('Europe/Zurich').to_date).to eq(Date.new(2026, 3, 29))

    update_duration(session, 150)

    expect(clock(span.reload.end_time)).to eq('04:00')
  end

  it 'keeps a span that the booking path writes in the same transaction' do
    session = nil
    span = nil

    ActiveRecord::Base.transaction do
      session = create_session(duration: 90)
      span = create_span(session, start_time: '14:00', end_time: '15:30')
    end

    expect(span.reload.duration_minutes).to eq(90)
    expect(clock(span.end_time)).to eq('15:30')
  end

  it 'drops the span and logs the time entry id when the new end passes midnight' do
    session = create_session(duration: 30)
    span = create_span(session, start_time: '23:00', end_time: '23:30')
    allow(Rails.logger).to receive(:warn)

    update_duration(session, 90)

    expect(LalabasePlus::TimeSessionSpan.where(time_session_id: span.time_session_id)).to be_empty
    expect(session.reload.duration).to eq(90)
    expect(Rails.logger).to have_received(:warn)
      .with("lalabase_plus: dropped time session span for time_session_id=#{session.id}")
  end

  it 'leaves the span in place when the duration did not change' do
    session = create_session(duration: 90)
    span = create_span(session, start_time: '14:00', end_time: '15:30')

    session.update!(description: 'a different topic')

    expect(clock(span.reload.end_time)).to eq('15:30')
  end

  it 'keeps the span through a soft delete and syncs it again after a restore' do
    session = create_session(duration: 90)
    span = create_span(session, start_time: '14:00', end_time: '15:30')

    session.update_columns(deleted_at: Time.current)
    expect(LalabasePlus::TimeSessionSpan.where(time_session_id: session.id)).to exist

    session.update!(deleted_at: nil)
    expect(span.reload.duration_minutes).to eq(90)

    update_duration(session, 60)
    expect(clock(span.reload.end_time)).to eq('15:00')
  end

  it 'deletes the span with a hard-deleted time entry' do
    session = create_session(duration: 90)
    create_span(session, start_time: '14:00', end_time: '15:30')

    session.destroy!

    expect(LalabasePlus::TimeSessionSpan.where(time_session_id: session.id)).to be_empty
  end

  it 'writes a duration-only entry without inventing a span' do
    session = create_session(duration: 60)

    update_duration(session, 120)

    expect(session.reload.duration).to eq(120)
    expect(LalabasePlus::TimeSessionSpan.find_by(time_session_id: session.id)).to be_nil
  end
end
