# frozen_string_literal: true

module LalabasePlus
  module Tools
    # The shared half of the three organisation admin tag tools: the R9
    # permission check (the dispatcher hides them without it, this refuses a call
    # that arrives anyway), the token-reach organisation, and the mapping of one
    # Tags::Admin outcome to a tool Result.
    class TagAdminTool < Base
      def self.scope_mode
        :token
      end

      def self.requires_actor?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.mutating?
        true
      end

      def self.admin?
        true
      end

      # @return [Array(Hash, Organisation)] the symbolized args and the resolved
      #   organisation, or [nil, Result] to answer instead
      def self.resolve(args:, context:)
        return [nil, ::Lalabase::Tools::Result.new(error: 'token context missing')] unless token_wide?(context)

        unless LalabasePlus::Permissions.admin_writes?(context.token)
          return [nil, ::Lalabase::Tools::Result.new(
            error: 'This token may not make organisation admin writes.', code: :forbidden
          )]
        end

        args = symbolized(args)
        organisation = TagAccess.organisation(context, args[:organisation_id])
        return [nil, organisation] if organisation.is_a?(::Lalabase::Tools::Result)

        [args, organisation]
      end

      def self.tag(organisation, raw_id)
        TagAccess.tag(organisation, raw_id)
      end

      def self.failure(outcome)
        case outcome.code
        when :not_found
          ::Lalabase::Tools::Result.new(error: outcome.message, code: :not_found)
        when :concurrent_change
          ::Lalabase::Tools::Result.refused(outcome.message, reason: outcome.code)
        else
          ::Lalabase::Tools::Result.invalid_input(outcome.message)
        end
      end
    end
  end
end
