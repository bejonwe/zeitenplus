# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::ExternalRefs::Record do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create(:user) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end
  let(:post) do
    ActsAsTenant.with_tenant(organisation) do
      create(:post, ticket: ticket, user: user, organisation: organisation)
    end
  end

  before { ActsAsTenant.current_tenant = organisation }

  it 'stores a ref on the record' do
    refs = described_class.call(record: post, refs: [{ kind: 'email_message_id', value: '<a@b.test>' }])

    expect(refs.size).to eq(1)
    expect(refs.first.record).to eq(post)
  end

  it 'returns the existing row on a replay' do
    entry = { kind: 'email_message_id', value: '<a@b.test>' }
    first = described_class.call(record: post, refs: [entry])
    second = described_class.call(record: post, refs: [entry])

    expect(second.first.id).to eq(first.first.id)
    expect(LalabasePlus::ExternalRef.count).to eq(1)
  end

  it 'refuses a missing kind or value' do
    expect do
      described_class.call(record: post, refs: [{ kind: '', value: '<a@b.test>' }])
    end.to raise_error(described_class::Invalid) { |error| expect(error.code).to eq(:kind_required) }

    expect do
      described_class.call(record: post, refs: [{ kind: 'email_message_id', value: '' }])
    end.to raise_error(described_class::Invalid) { |error| expect(error.code).to eq(:value_required) }
  end
end
