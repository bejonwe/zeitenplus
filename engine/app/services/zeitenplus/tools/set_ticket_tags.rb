# frozen_string_literal: true

module Zeitenplus
  module Tools
    # set_ticket_tags on MCP+: add and/or remove tag names on one ticket (R4 §1).
    # The rule is Zeitenplus::Tickets::TagChange, the same object plus REST's
    # POST /api/plus/v1/tickets/:id/tags calls, so the two surfaces cannot drift.
    #
    # A ticket is addressed either by ticket_id (UUID) or by project_id and
    # number (the "#42" users see). Token-wide (scope_mode :token): the call
    # reaches as far as the token, and the ticket is read through
    # Base.readable_tickets, so a missing, foreign, unreadable and out-of-reach
    # ticket all answer the same empty result. Record-mode: the ticket is
    # authorized :update? before the write, and the tripwire stays armed.
    #
    # Mutating (D3): a read-only token never reaches it, and the MCP+ dispatcher
    # hides it from such a token's tool list.
    class SetTicketTags < Base
      ARGUMENTS = %i[ticket_id project_id number add remove].freeze
      NOT_FOUND = 'No ticket found.'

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
        'set_ticket_tags'
      end

      def self.foreign_text
        "the ticket's title and tag names"
      end

      def self.description
        'Adds and/or removes tag names on one ticket, addressed by ticket_id (UUID) or by ' \
          'project_id and number ("#42"). Adding a name the ticket already has and removing one ' \
          'it does not carry change nothing, so repeating a call is safe. Invalid names (blank, ' \
          'a comma, longer than 30 characters) are refused and nothing is written. Returns the ' \
          'ticket id, number, title and its tags.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            ticket_id: { type: 'string', description: 'UUID of the ticket. Give this or project_id plus number.' },
            project_id: { type: 'string', description: 'UUID of the project, with number.' },
            number: { type: 'string', description: 'Ticket number as shown in the app ("42" or "#42"), with project_id.' },
            add: { type: 'array', items: { type: 'string' },
                   description: 'Tag names to add. Existing tags and new ones are both allowed.' },
            remove: { type: 'array', items: { type: 'string' },
                      description: 'Tag names to remove. A name the ticket does not carry is ignored.' }
          },
          required: []
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        unknown = args.keys - ARGUMENTS
        return ::Lalabase::Tools::Result.invalid_input("unknown arguments: #{unknown.join(', ')}") if unknown.any?

        change = Zeitenplus::Tickets::TagChange.parse(add: args[:add], remove: args[:remove])
        return refusal(change) if change.refused?

        address = locate(args)
        return address if address.is_a?(::Lalabase::Tools::Result)
        return not_found if address.nil?

        write(address, change, context)
      end

      # [organisation, conditions] for the addressed ticket, a refusal Result
      # for malformed arguments, or nil when the address names nothing (also:
      # an unreachable or foreign one, which must read like a missing one).
      def self.locate(args)
        ticket_id = args[:ticket_id].to_s.strip
        return with_ticket_id(args, ticket_id) unless ticket_id.empty?

        with_project_number(args)
      end
      private_class_method :locate

      def self.with_ticket_id(args, ticket_id)
        return ::Lalabase::Tools::Result.invalid_input('give ticket_id or project_id and number, not both') if args[:project_id].present? || args[:number].present?

        return ::Lalabase::Tools::Result.invalid_input('invalid ticket_id format') unless ticket_id.match?(UUID_FORMAT)

        organisation_id = ActsAsTenant.without_tenant { Ticket.where(id: ticket_id).pick(:organisation_id) }
        address(organisation_id, { id: ticket_id })
      end
      private_class_method :with_ticket_id

      def self.with_project_number(args)
        project_id = args[:project_id].to_s.strip
        number = Lalabase::Tools::TicketNumber.parse(args[:number])
        return ::Lalabase::Tools::Result.invalid_input('project_id is required when ticket_id is absent') if project_id.empty?
        return ::Lalabase::Tools::Result.invalid_input('invalid project_id format') unless project_id.match?(UUID_FORMAT)
        return ::Lalabase::Tools::Result.invalid_input('number is required when ticket_id is absent') if args[:number].to_s.strip.empty?
        return ::Lalabase::Tools::Result.invalid_input('invalid number') if number.nil?

        organisation_id = ActsAsTenant.without_tenant { Project.where(id: project_id).pick(:organisation_id) }
        address(organisation_id, { project_id: project_id, number: number })
      end
      private_class_method :with_project_number

      # nil when the address itself is unknown: the empty result, not a refusal.
      # The conditions are built into a relation only INSIDE the organisation's
      # tenant (write): Ticket's default scope needs a tenant even to build one.
      def self.address(organisation_id, conditions)
        return nil if organisation_id.nil?

        organisation = ActsAsTenant.without_tenant { Organisation.find_by(id: organisation_id) }
        organisation && [organisation, conditions]
      end
      private_class_method :address

      def self.write((organisation, conditions), change, context)
        payload = nil
        ActsAsTenant.with_tenant(organisation) do
          relation = Ticket.where(**conditions)
          ticket = readable_tickets(read_context(context, organisation), relation).take
          next if ticket.nil?

          authorize!(context, ticket, :update?)
          change.write(ticket: ticket, actor: context.actor)
          payload = Zeitenplus::Tickets::TagChange.payload(ticket)
        end
        return not_found if payload.nil?

        json_result(payload)
      end
      private_class_method :write

      # readable_tickets reads the actor, the token and the organisation; a
      # token-wide context carries no organisation, so the address supplies it.
      def self.read_context(context, organisation)
        Lalabase::Tools::Context.new(actor: context.actor, organisation: organisation, project: nil,
                                     chat: nil, authorization: context.authorization, token: context.token)
      end
      private_class_method :read_context

      def self.refusal(change)
        return ::Lalabase::Tools::Result.invalid_input(change.message) if change.refusal == :not_a_list

        ::Lalabase::Tools::Result.refused(change.message, reason: :tag_invalid)
      end
      private_class_method :refusal

      def self.not_found
        ::Lalabase::Tools::Result.new(content: NOT_FOUND, citations: [], kind: :empty)
      end
      private_class_method :not_found
    end
  end
end
