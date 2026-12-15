# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ create_time_session_plus — books time on a ticket through the shared
    # Zeitenplus::TimeSessions::Booking, the same rule
    # POST /api/plus/v1/tickets/:ticket_id/time_sessions uses (S5 tags, S7.2
    # start/end).
    #
    # Token-scoped: the ticket is found in the token's reach, without the
    # project gate of the core tool, then authorized as a record (ticket :show?
    # and session :create?, the project's time permission). Mutating, so a
    # read-only token is refused by the MCP seam.
    class CreateTimeSessionPlus < Base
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
        'create_time_session_plus'
      end

      def self.foreign_text
        nil
      end

      def self.description
        'Books time on a ticket (identified by its UUID) for you, the token owner. Give ' \
          'the duration as duration ("1:30" for hours:minutes, "90" for minutes, "1.5" for ' \
          'decimal hours) or as duration_minutes (integer), not both; at most 24 hours per ' \
          'booking. Alternatively give start_time and end_time ("HH:MM", wall clock): the ' \
          'duration is their difference, and a duration you also give must match. occurred_on ' \
          'is the DATE of the work (ISO 8601 date, or a timestamp whose time of day is dropped) ' \
          'and defaults to today in your profile time zone. tags is a list of tag names. ' \
          'Returns the booked time session as JSON; warnings lists overlapping entries of the ' \
          'same day.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            ticket_id: { type: 'string', description: 'UUID of the ticket to book time on.' },
            duration: { type: 'string', description: 'Duration as "1:30" (h:mm), "90" (minutes) or "1.5" (hours).' },
            duration_minutes: { type: 'integer', description: 'Duration in minutes (alternative to duration).' },
            start_time: { type: 'string', description: 'Start time of the work as "HH:MM" (wall clock).' },
            end_time: { type: 'string', description: 'End time of the work as "HH:MM" (wall clock).' },
            occurred_on: { type: 'string',
                           description: 'Date of the work: ISO 8601 date, or a timestamp read as the date ' \
                                        'it falls on in your time zone; defaults to today.' },
            description: { type: 'string', description: 'Internal description of the work.' },
            customer_description: { type: 'string', description: 'Description as shown to the customer.' },
            tags: { type: 'array', items: { type: 'string' },
                    description: 'Tag names for the entry (for example a cost centre).' }
          },
          required: ['ticket_id']
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        ticket_id = args[:ticket_id].to_s.strip
        return ::Lalabase::Tools::Result.invalid_input('ticket_id is required') if ticket_id.empty?
        return ::Lalabase::Tools::Result.invalid_input('invalid ticket_id format') unless ticket_id.match?(UUID_FORMAT)

        booking = ::Zeitenplus::TimeSessions::Booking.parse(
          actor: context.actor,
          duration_string: args[:duration], duration_minutes: args[:duration_minutes],
          start_time: args[:start_time], end_time: args[:end_time],
          occurred_on: args[:occurred_on], description: args[:description],
          customer_description: args[:customer_description],
          tags: args.key?(:tags) ? args[:tags] : ::Zeitenplus::TimeSessions::Booking::TAGS_ABSENT
        )
        return ::Lalabase::Tools::Result.refused(booking.message, reason: booking.refusal) if booking.refused?

        address = ActsAsTenant.without_tenant do
          ::Ticket.where(id: ticket_id).pick(:organisation_id, :project_id)
        end
        return empty_result(ticket_id) if address.nil?

        organisation_id, project_id = address
        return empty_result(ticket_id) unless context.reach.project_id?(organisation_id, project_id)

        organisation = ::Organisation.find(organisation_id)
        ActsAsTenant.with_tenant(organisation) do
          relation = ::Ticket.where(organisation_id: organisation_id, project_id: project_id, id: ticket_id)
          ticket = ::Tickets::ReadableForToken.call(
            user: context.actor, organisation: organisation, relation: relation, token: context.token
          ).first
          next empty_result(ticket_id) if ticket.nil?

          # Two checks, as in the core tool: :show? proves the actor may see the
          # ticket at all, :create? proves the time permission in the project.
          authorize!(context, ticket, :show?)
          session = booking.build(ticket: ticket)
          authorize!(context, session, :create?)

          outcome = booking.save(session)
          next json_result(row_with_warnings(outcome)) if outcome.success?

          failure_result(outcome)
        end
      end

      def self.empty_result(ticket_id)
        ::Lalabase::Tools::Result.new(content: "No ticket found for #{ticket_id}.", citations: [], kind: :empty)
      end
      private_class_method :empty_result

      def self.row_with_warnings(outcome)
        ::Zeitenplus::TimeSessions::Serializer.row(outcome.session)
                                              .merge(warnings: outcome.warnings)
      end
      private_class_method :row_with_warnings

      def self.failure_result(outcome)
        refusal = outcome.refusal
        return ::Lalabase::Tools::Result.new(error: 'booking failed: unexpected error') if refusal == :internal_error

        if refusal == :validation_failed
          return ::Lalabase::Tools::Result.refused(
            Array(outcome.errors).join(', '), reason: :validation_failed
          )
        end

        ::Lalabase::Tools::Result.refused(
          outcome.message || ::Zeitenplus::TimeSessions::Amendment.refusal_text(refusal),
          reason: refusal
        )
      end
      private_class_method :failure_result
    end
  end
end
