# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::ExternalRef do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:user) { create(:user) }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end

  before { ActsAsTenant.current_tenant = organisation }

  def build_ref(record: ticket, kind: 'email_message_id', value: '<mail@example.test>', org: organisation)
    described_class.new(organisation: org, record: record, kind: kind, value: value)
  end

  it 'is valid for a ticket of its organisation' do
    expect(build_ref).to be_valid
  end

  it 'accepts a comment as the record' do
    post = create(:post, ticket: ticket, user: user, organisation: organisation)
    expect(build_ref(record: post)).to be_valid
  end

  it 'is unique per organisation, kind and value' do
    build_ref.save!

    duplicate = build_ref
    expect(duplicate).not_to be_valid
    expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'allows the same value for another kind or another organisation' do
    build_ref.save!

    expect(build_ref(kind: 'other_id')).to be_valid

    other_ticket = ActsAsTenant.with_tenant(other_organisation) do
      create(:ticket, project: create(:project, organisation: other_organisation),
                      organisation: other_organisation, creator: user)
    end
    ActsAsTenant.with_tenant(other_organisation) do
      fetched = described_class.new(organisation: other_organisation, record: other_ticket,
                                    kind: 'email_message_id', value: '<mail@example.test>')
      expect(fetched).to be_valid
    end
  end

  it 'refuses a record of another organisation' do
    other_ticket = ActsAsTenant.with_tenant(other_organisation) do
      create(:ticket, project: create(:project, organisation: other_organisation),
                      organisation: other_organisation, creator: user)
    end
    ref = build_ref(record: other_ticket)
    expect(ref).not_to be_valid
    expect(ref.errors[:record]).to be_present
  end
end
