# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ delete_time_session — soft-deletes one booking, as DELETE
    # /api/plus/v1/time_sessions/:id does (R6 §4, §5).
    #
    # Destructive, so it requires confirm: true; without it the tool answers
    # `confirmation_required` and touches nothing. Token-scoped and record-mode:
    # the entry is found within the token's reach, then TimeSessionPolicy#destroy?
    # is authorized under the record's own tenant. A billed entry is refused.
    class DeleteTimeSession < Base
      def self.scope_mode
        :token
      end

      def self.requires_actor?
        true
      end

      def self.mutating?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.tool_name
        'delete_time_session'
      end

      def self.foreign_text
        nil
      end

      def self.description
        'Deletes one time entry by its UUID (soft delete: it disappears from the lists and ' \
          'from totals, and the row is kept for billing history). Requires confirm: true — ' \
          'call it once without confirm only if you need the confirmation question. A billed ' \
          'entry cannot be deleted. Returns the id and deleted: true.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            time_session_id: { type: 'string', description: 'UUID of the time entry to delete.' },
            confirm: { type: 'boolean',
                       description: 'Must be true. A call without it is refused with confirmation_required.' }
          },
          required: ['time_session_id']
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        # The confirmation is checked before the lookup: an unconfirmed probe must
        # not reveal whether an id exists.
        if args[:confirm] != true
          return ::Lalabase::Tools::Result.refused('deleting a time entry requires confirm: true',
                                                   reason: :confirmation_required)
        end

        id = args[:time_session_id].to_s.strip
        return ::Lalabase::Tools::Result.invalid_input('time_session_id is required') if id.empty?
        return ::Lalabase::Tools::Result.invalid_input('invalid time_session_id format') unless id.match?(UUID_FORMAT)

        session = ::Zeitenplus::TimeSessions::Lookup.call(id: id, reach: context.reach)
        return ::Lalabase::Tools::Result.new(content: "No time session found for #{id}.", citations: [], kind: :empty) if session.nil?

        ActsAsTenant.with_tenant(session.organisation) do
          next refused(:billed) if session.billed?

          authorize!(context, session, :destroy?)
          session.update_column(:deleted_at, Time.current)
          json_result({ id: session.id, deleted: true })
        end
      end

      def self.refused(refusal)
        ::Lalabase::Tools::Result.refused(::Zeitenplus::TimeSessions::Amendment.refusal_text(refusal), reason: refusal)
      end
      private_class_method :refused
    end
  end
end
