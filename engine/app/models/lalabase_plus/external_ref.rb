# frozen_string_literal: true

module LalabasePlus
  # R8 option A: one external identifier (an email Message-ID today) attached
  # to a ticket or a comment.
  #
  # The row is a SIDECAR: it lives beside the core record and never changes it.
  # `record` is polymorphic because an inbound mail names the ticket it created
  # or the comment it became, and the outbound reply reads the latest inbound
  # id from either.
  #
  # Uniqueness is per organisation + kind + value (the database index is the
  # rule; the model adds the readable validation). A replay therefore finds the
  # existing row instead of writing a second one.
  class ExternalRef < ApplicationRecord
    self.table_name = 'plus_external_refs'

    RECORD_TYPES = %w[Ticket Post].freeze
    MAX_VALUE_LENGTH = 255

    acts_as_tenant(:organisation)

    belongs_to :organisation
    belongs_to :record, polymorphic: true

    validates :kind, presence: true, length: { maximum: 64 }
    validates :value, presence: true, length: { maximum: MAX_VALUE_LENGTH }
    validates :value, uniqueness: { scope: %i[organisation_id kind] }, if: -> { kind.present? && value.present? }
    validate :record_type_known
    validate :record_in_organisation

    private

    def record_type_known
      return if record_type.blank? || RECORD_TYPES.include?(record_type)

      errors.add(:record, :invalid)
    end

    def record_in_organisation
      return if record.blank? || organisation_id.blank?
      return if record.organisation_id == organisation_id

      errors.add(:record, :invalid)
    end
  end
end
