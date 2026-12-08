# frozen_string_literal: true

module Zeitenplus
  # An in-progress work session started before a final duration or end time is
  # known. Finished via `Zeitenplus::TimeSessions::ActiveFinish`, which books a
  # real `TimeSession` (+ optional `TimeSessionSpan`) and deletes this row in
  # one transaction.
  class ActiveTimeSession < ApplicationRecord
    self.table_name = 'plus_active_time_sessions'

    belongs_to :organisation
    belongs_to :user
    belongs_to :project
    belongs_to :ticket, optional: true
    belongs_to :meeting, optional: true

    acts_as_tenant(:organisation)

    validates :organisation_id, :user_id, :project_id, :occurred_on, :start_time, presence: true
    validate :at_most_one_subject
    validate :project_belongs_to_organisation
    validate :subject_belongs_to_project

    def subject
      ticket || meeting
    end

    def start_time_string
      start_time&.strftime('%H:%M')
    end

    private

    def at_most_one_subject
      return unless ticket_id.present? && meeting_id.present?

      errors.add(:base, :single_subject)
    end

    def project_belongs_to_organisation
      return if project_id.blank? || organisation_id.blank?
      return if project&.organisation_id == organisation_id

      errors.add(:project, :outside_organisation, message: I18n.t('zeitenplus.errors.project_outside_organisation'))
    end

    def subject_belongs_to_project
      return if project_id.blank?
      return if [ticket, meeting].compact.all? { |item| item.project_id == project_id }

      errors.add(:base, :subject_in_other_project)
    end
  end
end
