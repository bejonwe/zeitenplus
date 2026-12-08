# frozen_string_literal: true

module Zeitenplus
  # Access control for a user's in-progress ("started work") sessions.
  # Each active session belongs strictly to its owner and requires
  # `:time_sessions, :write` on the target project.
  class ActiveTimeSessionPolicy < ::ApplicationPolicy
    class Scope < ::ApplicationPolicy::Scope
      def resolve
        scope.where(user_id: user.id, organisation_id: user.active_organisations.select(:id))
      end
    end

    def create?
      writable_own_project?
    end

    def update?
      writable_own_project?
    end

    def destroy?
      writable_own_project?
    end

    def finish?
      writable_own_project?
    end

    private

    def writable_own_project?
      return false unless record.user_id == user.id
      return false if organisation.present? && record.organisation_id != organisation.id
      return false if record.project.blank? || record.project.organisation_id != record.organisation_id

      ::ProjectPolicy.new(user, record.project).area_access?(:time_sessions, :write)
    end
  end
end
