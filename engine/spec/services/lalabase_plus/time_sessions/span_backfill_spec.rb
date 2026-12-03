# frozen_string_literal: true

require_relative '../../../engine_helper'

# Unit contract of the S7.3 backfill (R1 §6): the description prefix is the
# only source, a span is written only when it equals the duration, nothing is
# rewritten, and a second apply changes nothing. The rake task is a thin
# wrapper around this object.
RSpec.describe LalabasePlus::TimeSessions::SpanBackfill do
  include PlusApiHelpers

  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let(:other_user) { create_plus_actor(organisation: other_organisation) }
  let(:other_project) { create_plus_project(organisation: other_organisation) }

  after { ActsAsTenant.current_tenant = nil }

  def book(description:, duration:, project: self.project, creator: user)
    create_plus_time_session(
      project: project, creator: creator, description: description, duration: duration,
      occurred_on: Time.zone.parse('2026-12-01')
    )
  end

  def backfill(apply: false, organisation_id: nil)
    described_class.new(organisation_id: organisation_id, apply: apply).call
  end

  def span_for(time_session)
    LalabasePlus::TimeSessionSpan.find_by(time_session_id: time_session.id)
  end

  def clock(value)
    value.strftime('%H:%M')
  end

  describe 'a prefix that matches the duration' do
    it 'creates the span for both dash variants' do
      en_dash = book(description: '14:00–15:30 · Design review', duration: 90)
      hyphen = book(description: '  9:05-10:05 · Überarbeitung  ', duration: 60)

      result = backfill(apply: true)

      expect(result.matched).to eq(2)
      expect(result.created).to eq(2)
      expect(clock(span_for(en_dash).start_time)).to eq('14:00')
      expect(clock(span_for(en_dash).end_time)).to eq('15:30')
      expect(clock(span_for(hyphen).start_time)).to eq('09:05')
      expect(clock(span_for(hyphen).end_time)).to eq('10:05')
    end
  end

  describe 'a prefix that does not match the duration' do
    it 'counts it as mismatched and writes nothing' do
      entry = book(description: '14:00–15:30 · Design review', duration: 60)

      result = backfill(apply: true)

      expect(result.mismatched).to eq(1)
      expect(result.matched).to eq(0)
      expect(result.created).to eq(0)
      expect(span_for(entry)).to be_nil
    end

    it 'counts an end at or before the start as mismatched' do
      entry = book(description: '15:30–14:00 · Backwards', duration: 60)

      result = backfill(apply: true)

      expect(result.mismatched).to eq(1)
      expect(span_for(entry)).to be_nil
    end
  end

  describe 'an entry without the prefix' do
    it 'counts it as unparsed and writes nothing' do
      entry = book(description: 'Design review', duration: 90)

      result = backfill(apply: true)

      expect(result.unparsed).to eq(1)
      expect(result.matched).to eq(0)
      expect(span_for(entry)).to be_nil
    end

    it 'counts an impossible clock value as unparsed' do
      entry = book(description: '25:00–26:00 · Not a time', duration: 60)

      result = backfill(apply: true)

      expect(result.unparsed).to eq(1)
      expect(span_for(entry)).to be_nil
    end
  end

  describe 'the description' do
    it 'stays byte-identical after a successful apply' do
      description = "  14:00–15:30 · Überarbeitung — Kunde  \n"
      entry = book(description: description, duration: 90)

      backfill(apply: true)

      expect(entry.reload.description).to eq(description)
      expect(entry.description.bytes).to eq(description.bytes)
    end
  end

  describe 'dry run' do
    it 'counts a match but writes nothing' do
      entry = book(description: '14:00–15:30 · Design review', duration: 90)

      result = backfill

      expect(result.applied).to be(false)
      expect(result.matched).to eq(1)
      expect(result.created).to eq(0)
      expect(span_for(entry)).to be_nil
    end
  end

  describe 'apply' do
    it 'writes the span' do
      entry = book(description: '14:00–15:30 · Design review', duration: 90)

      result = backfill(apply: true)

      expect(result.applied).to be(true)
      expect(result.created).to eq(1)
      expect(span_for(entry)).to be_present
    end
  end

  describe 'a second apply run' do
    it 'finds the existing span and changes nothing' do
      entry = book(description: '14:00–15:30 · Design review', duration: 90)
      backfill(apply: true)
      span = span_for(entry)
      stamps = [span.created_at, span.updated_at]

      result = nil
      expect { result = backfill(apply: true) }.not_to(change { LalabasePlus::TimeSessionSpan.count })

      expect(result.created).to eq(0)
      expect(result.already_has_span).to eq(1)
      expect(result.matched).to eq(0)
      reloaded = LalabasePlus::TimeSessionSpan.find(entry.id)
      expect([reloaded.created_at, reloaded.updated_at]).to eq(stamps)
    end
  end

  describe 'an organisation filter' do
    it 'scans and writes only that organisation' do
      own = book(description: '14:00–15:30 · Own', duration: 90)
      book(description: '14:00–15:30 · Foreign', duration: 90, project: other_project, creator: other_user)

      result = backfill(apply: true, organisation_id: organisation.id)

      expect(result.scanned).to eq(1)
      expect(result.matched).to eq(1)
      expect(span_for(own)).to be_present
      expect(LalabasePlus::TimeSessionSpan.count).to eq(1)
    end
  end

  describe 'cross-tenant safety' do
    it 'leaves another organisation and its entries untouched' do
      foreign = book(description: '14:00–15:30 · Foreign', duration: 90,
                     project: other_project, creator: other_user)
      own = book(description: '14:00–15:30 · Own', duration: 90)
      foreign_description = foreign.description

      backfill(apply: true, organisation_id: organisation.id)

      expect(span_for(own)).to be_present
      expect(span_for(foreign)).to be_nil
      expect(foreign.reload.description).to eq(foreign_description)
    end
  end

  describe 'organisation id validation' do
    it 'refuses a value that is not a UUID' do
      expect { backfill(organisation_id: 'not-a-uuid') }
        .to raise_error(described_class::InvalidOrganisationId, /expected a UUID/)
    end

    it 'refuses a UUID that names no organisation' do
      expect { backfill(organisation_id: SecureRandom.uuid) }
        .to raise_error(described_class::OrganisationNotFound, /no organisation/)
    end
  end
end
