# frozen_string_literal: true

require_relative '../../../engine_helper'

# The Zeiten+ time session row: the core row plus tags, start/end and (since the
# billing write) the invoice number and the Abrechnung the entry is in.
RSpec.describe Zeitenplus::TimeSessions::Serializer do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:session) { create_plus_time_session(project: project, creator: user, duration: 45) }

  after { ActsAsTenant.current_tenant = nil }

  def row_for(entry)
    ActsAsTenant.with_tenant(organisation) { described_class.row(TimeSession.find(entry.id)) }
  end

  it 'keeps every core key and adds the plus keys' do
    row = row_for(session)
    core = ActsAsTenant.with_tenant(organisation) { TimeSessions::Serializer.row(TimeSession.find(session.id)) }

    expect(row).to include(core)
    expect(row.keys - core.keys).to eq(%i[tags start_time end_time invoice_number billing_id])
  end

  it 'answers null invoice_number and billing_id for an entry in no Abrechnung' do
    expect(row_for(session)).to include(billed: false, invoice_number: nil, billing_id: nil)
  end

  it 'answers the Abrechnung id and no invoice number for an entry in an unbilled Abrechnung' do
    group = ActsAsTenant.with_tenant(organisation) do
      create(:time_session_group, organisation: organisation, creator: user).tap do |created|
        TimeSession.where(id: session.id).update_all(time_session_group_id: created.id)
      end
    end

    expect(row_for(session)).to include(billed: false, invoice_number: nil, billing_id: group.id)
  end

  it 'answers the invoice number and the Abrechnung id for a billed entry' do
    group = ActsAsTenant.with_tenant(organisation) do
      create(:time_session_group, organisation: organisation, creator: user).tap do |created|
        TimeSession.where(id: session.id).update_all(time_session_group_id: created.id)
        TimeSessionGroupBillingService.mark_as_billed(created, invoice_number: 'RE-2026-7')
      end
    end

    expect(row_for(session)).to include(billed: true, invoice_number: 'RE-2026-7', billing_id: group.id)
  end
end
