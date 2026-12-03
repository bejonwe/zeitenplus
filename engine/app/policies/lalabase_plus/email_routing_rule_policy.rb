# frozen_string_literal: true

module LalabasePlus
  # R8 option A: who may manage an organisation's email routing rules.
  #
  # Reading follows active membership (the token's reach is checked separately
  # by the controller). Every write is an organisation admin write: the caller
  # needs the account-admin role through Pundit AND the plus admin grant on the
  # token (BaseController#require_admin_writes!). Both, never either.
  class EmailRoutingRulePolicy < ::ApplicationPolicy
    class Scope < ::ApplicationPolicy::Scope
      def resolve
        scope.where(organisation_id: user.active_organisations.select(:id))
      end
    end

    def index?
      active_member?
    end

    def show?
      active_member?
    end

    def create?
      account_admin?
    end

    def update?
      account_admin?
    end

    def destroy?
      account_admin?
    end

    private

    def active_member?
      organisation.present? && user.active_member_of_organisation?(organisation)
    end
  end
end
