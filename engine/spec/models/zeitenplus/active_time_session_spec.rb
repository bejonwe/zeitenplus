# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe Zeitenplus::ActiveTimeSession, type: :model do
  let(:organisation) { create(:organisation) }
  let(:user) { create(:user) }
  let(:project) do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
  end
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, organisation: organisation, project: project, creator: user)
    end
  end
  let(:meeting) do
    ActsAsTenant.with_tenant(organisation) do
      create(:meeting, organisation: organisation, project: project, creator: user)
    end
  end

  before do
    ActsAsTenant.with_tenant(organisation) do
      create(:membership, user: user, organisation: organisation, active: true)
    end
    ActsAsTenant.current_tenant = organisation
  end

  after { ActsAsTenant.current_tenant = nil }

  def build_active(attrs = {})
    described_class.new(
      {
        organisation: organisation,
        user: user,
        project: project,
        occurred_on: Date.new(2026, 12, 8),
        start_time: '09:30'
      }.merge(attrs)
    )
  end

  describe 'validations' do
    it 'accepts a project-only, ticket, or meeting active session' do
      expect(build_active).to be_valid
      expect(build_active(ticket: ticket)).to be_valid
      expect(build_active(meeting: meeting)).to be_valid
    end

    it 'requires organisation, user, project, occurred_on, and start_time' do
      ActsAsTenant.without_tenant do
        session = described_class.new
        expect(session).not_to be_valid
        expect(session.errors[:organisation_id]).to be_present
        expect(session.errors[:user_id]).to be_present
        expect(session.errors[:project_id]).to be_present
        expect(session.errors[:occurred_on]).to be_present
        expect(session.errors[:start_time]).to be_present
      end
    end

    it 'refuses setting both ticket and meeting' do
      session = build_active(ticket: ticket, meeting: meeting)
      expect(session).not_to be_valid
      expect(session.errors[:base]).to be_present
    end

    it 'refuses a project belonging to another organisation' do
      other_org = create(:organisation)
      other_project = ActsAsTenant.with_tenant(other_org) { create(:project, organisation: other_org) }

      session = build_active(project: other_project)
      expect(session).not_to be_valid
      expect(session.errors[:project]).to be_present
    end

    it 'refuses a ticket or meeting belonging to another project' do
      other_project = ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
      foreign_ticket = ActsAsTenant.with_tenant(organisation) do
        create(:ticket, organisation: organisation, project: other_project, creator: user)
      end

      session = build_active(ticket: foreign_ticket)
      expect(session).not_to be_valid
      expect(session.errors[:base]).to be_present
    end
  end

  describe '#subject and #start_time_string' do
    it 'returns the subject and formatted HH:MM start time' do
      session = build_active(ticket: ticket, start_time: '08:05')
      expect(session.subject).to eq(ticket)
      expect(session.start_time_string).to eq('08:05')

      project_only = build_active
      expect(project_only.subject).to be_nil
    end
  end
end
