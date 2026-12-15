# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ update_time_session — one edit of one booking through the shared
    # Zeitenplus::TimeSessions::Amendment, the same rule PATCH
    # /api/plus/v1/time_sessions/:id calls (R6 §3, §5; S5 tags and S7.2
    # start/end included).
    #
    # Token-scoped and record-mode: the entry is found within the token's reach,
    # then TimeSessionPolicy#update? is authorized under the record's own tenant
    # (the creator rule: own entries with edit-own, other people's with edit-all).
    # Mutating, so a read-only token is refused by the MCP seam.
    class UpdateTimeSession < Base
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
        'update_time_session'
      end

      def self.foreign_text
        'time entry descriptions, tag names and the names of people'
      end

      def self.description
        'Updates one time entry by its UUID. Only the fields you give change: occurred_on ' \
          '(YYYY-MM-DD or an ISO 8601 timestamp), duration_minutes (a whole number, at most ' \
          '1440) or duration, start_time and end_time ("HH:MM", wall clock; giving both sets ' \
          'the duration, giving start alone derives the end from the duration), description, ' \
          'customer_description, tags (a list of names that replaces the entry\'s tags) and ' \
          'ticket_id (a ticket in the SAME project; to rebook on another project, move the ' \
          'ticket or create a new entry). A billed entry cannot be changed. Returns the ' \
          'updated entry as JSON; warnings lists overlapping entries of the same day.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            time_session_id: { type: 'string', description: 'UUID of the time entry to update.' },
            occurred_on: { type: 'string', description: 'Date of the work, YYYY-MM-DD or an ISO 8601 timestamp.' },
            duration_minutes: { type: 'integer', description: 'Duration in minutes (1..1440).' },
            duration: { type: 'string', description: 'Duration as "1:30" (h:mm), "90" (minutes) or "1.5" (hours).' },
            start_time: { type: 'string', description: 'Start time of the work as "HH:MM" (wall clock).' },
            end_time: { type: 'string', description: 'End time of the work as "HH:MM" (wall clock).' },
            description: { type: 'string', description: 'Internal description of the work.' },
            customer_description: { type: 'string', description: 'Description as shown to the customer.' },
            tags: { type: 'array', items: { type: 'string' },
                    description: 'Tag names; replaces the entry\'s tag list.' },
            ticket_id: { type: 'string',
                         description: 'UUID of a ticket in the same project, or null to clear the ticket.' }
          },
          required: ['time_session_id']
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        id = args[:time_session_id].to_s.strip
        return ::Lalabase::Tools::Result.invalid_input('time_session_id is required') if id.empty?
        return ::Lalabase::Tools::Result.invalid_input('invalid time_session_id format') unless id.match?(UUID_FORMAT)

        session = ::Zeitenplus::TimeSessions::Lookup.call(id: id, reach: context.reach)
        return ::Lalabase::Tools::Result.new(content: "No time session found for #{id}.", citations: [], kind: :empty) if session.nil?

        ActsAsTenant.with_tenant(session.organisation) do
          return refused(:billed) if session.billed?

          authorize!(context, session, :update?)
          outcome = ::Zeitenplus::TimeSessions::Amendment.call(
            session: session, actor: context.actor, attributes: args.except(:time_session_id)
          )
          next json_result(row_with_warnings(outcome)) if outcome.success?

          result_for(outcome)
        end
      end

      def self.row_with_warnings(outcome)
        ::Zeitenplus::TimeSessions::Serializer.row(outcome.session)
                                              .merge(warnings: outcome.warnings)
      end
      private_class_method :row_with_warnings

      def self.refused(refusal)
        ::Lalabase::Tools::Result.refused(::Zeitenplus::TimeSessions::Amendment.refusal_text(refusal), reason: refusal)
      end

      def self.result_for(outcome)
        refusal = outcome.refusal
        return ::Lalabase::Tools::Result.new(error: 'update failed: unexpected error') if refusal == :internal_error

        if ::Zeitenplus::TimeSessions::Booking::REFUSALS.include?(refusal)
          return ::Lalabase::Tools::Result.refused(
            outcome.message || ::Zeitenplus::TimeSessions::Amendment.refusal_text(refusal),
            reason: refusal
          )
        end
        return ::Lalabase::Tools::Result.invalid_input(Array(outcome.errors).join(', ')) if refusal == :validation_failed

        refused(refusal)
      end
      private_class_method :refused, :result_for
    end
  end
end
