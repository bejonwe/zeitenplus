# frozen_string_literal: true

module LalabasePlus
  # R8 option A, matching step 3: the ordered rule table that turns an inbound
  # mail's sender (and optionally its subject) into a project.
  #
  # The patterns are Ruby regular expressions, matched by the n8n pipeline
  # (`sender_pattern` against the from address, `subject_pattern` against the
  # subject). At least one of the two is required; a pattern that does not
  # compile is refused when it is saved, not when a mail arrives.
  #
  # The project must belong to the row's organisation. The model enforces the
  # same rule the API answers with a coded refusal.
  class EmailRoutingRule < ApplicationRecord
    self.table_name = 'plus_email_routing_rules'

    MAX_PATTERN_LENGTH = 255

    acts_as_tenant(:organisation)

    belongs_to :organisation
    belongs_to :project

    validates :position, numericality: { only_integer: true }
    validates :sender_pattern, :subject_pattern, length: { maximum: MAX_PATTERN_LENGTH }, allow_blank: true
    validate :at_least_one_pattern
    validate :patterns_compile
    validate :project_in_organisation

    scope :ordered, -> { order(:position, :created_at, :id) }

    private

    def at_least_one_pattern
      return if sender_pattern.present? || subject_pattern.present?

      errors.add(:base, :pattern_required, message: I18n.t('lalabase_plus.errors.pattern_required'))
    end

    def patterns_compile
      { sender_pattern: sender_pattern, subject_pattern: subject_pattern }.each do |attribute, pattern|
        next if pattern.blank?

        Regexp.new(pattern)
      rescue RegexpError
        errors.add(attribute, :invalid_pattern, message: I18n.t('lalabase_plus.errors.pattern_invalid'))
      end
    end

    def project_in_organisation
      return if project_id.blank? || organisation_id.blank?

      # The association is tenant-scoped, so a foreign project loads as nil:
      # that is the same refusal as one that is visibly in another organisation.
      message = I18n.t('lalabase_plus.errors.project_outside_organisation')
      return errors.add(:project, :outside_organisation, message: message) if project.nil?

      errors.add(:project, :outside_organisation, message: message) unless project.organisation_id == organisation_id
    end
  end
end
