# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe Zeitenplus::TimeSessions::ActiveFinish do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user, timezone: 'Europe/Berlin') }
  let(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
  end
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, organisation: organisation, project: project, creator: user)
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation,
                          role: create(:admin_role, organisation: organisation), active: true)
    end
    ActsAsTenant.current_tenant = organisation
  end

  after { ActsAsTenant.current_tenant = nil }

  def create_active(attrs = {})
    Zeitenplus::ActiveTimeSession.create!(
      {
        organisation: organisation,
        user: user,
        project: project,
        ticket: ticket,
        occurred_on: Date.new(2026, 12, 8),
        start_time: '09:45',
        description: 'Initial work',
        tag_list: 'backend'
      }.merge(attrs)
    )
  end

  it 'books a TimeSession and TimeSessionSpan from start_time + end_time and removes the active session' do
    active = create_active

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '09:45', end_time: '11:15', description: 'Finished task', tag_list: 'backend, ui' }
    )

    expect(outcome).to be_success
    expect(outcome.time_session).to be_persisted
    expect(outcome.time_session.duration).to eq(90)
    expect(outcome.time_session.description).to eq('Finished task')
    expect(outcome.time_session.tag_list).to match_array(%w[backend ui])
    expect(outcome.span).to be_persisted
    expect(outcome.span.start_time.strftime('%H:%M')).to eq('09:45')
    expect(outcome.span.end_time.strftime('%H:%M')).to eq('11:15')
    expect(Zeitenplus::ActiveTimeSession.where(id: active.id)).to be_empty
  end

  it 'derives end_time from start_time + duration_string when end_time is blank' do
    active = create_active

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '09:45', duration_string: '01:30' }
    )

    expect(outcome).to be_success
    expect(outcome.time_session.duration).to eq(90)
    expect(outcome.span.start_time.strftime('%H:%M')).to eq('09:45')
    expect(outcome.span.end_time.strftime('%H:%M')).to eq('11:15')
    expect(Zeitenplus::ActiveTimeSession.where(id: active.id)).to be_empty
  end

  it 'drops the span without failing when start_time + duration crosses midnight' do
    active = create_active(start_time: '23:15')

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '23:15', duration_string: '02:00' }
    )

    expect(outcome).to be_success
    expect(outcome.time_session.duration).to eq(120)
    expect(outcome.span).to be_nil
    expect(Zeitenplus::TimeSessionSpan.find_by(time_session_id: outcome.time_session.id)).to be_nil
    expect(Zeitenplus::ActiveTimeSession.where(id: active.id)).to be_empty
  end

  it 'books a duration-only TimeSession when start_time and end_time are cleared' do
    active = create_active

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '', end_time: '', duration_string: '01:15' }
    )

    expect(outcome).to be_success
    expect(outcome.time_session.duration).to eq(75)
    expect(outcome.span).to be_nil
    expect(Zeitenplus::ActiveTimeSession.where(id: active.id)).to be_empty
  end

  it 'refuses reversed end_time and leaves the active session untouched' do
    active = create_active

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '11:00', end_time: '10:00' }
    )

    expect(outcome).not_to be_success
    expect(outcome.errors).to include(I18n.t('zeitenplus.time_sessions.end_not_after_start'))
    expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_present
    expect(TimeSession.where(ticket: ticket)).to be_empty
  end

  it 'refuses missing duration when end_time is absent and keeps the active session intact' do
    active = create_active

    outcome = described_class.call(
      active_session: active,
      actor: user,
      params: { start_time: '09:45', end_time: '', duration_string: '' }
    )

    expect(outcome).not_to be_success
    expect(outcome.errors).not_to be_empty
    expect(Zeitenplus::ActiveTimeSession.find_by(id: active.id)).to be_present
    expect(TimeSession.where(ticket: ticket)).to be_empty
  end
end
