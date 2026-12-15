# frozen_string_literal: true

module Zeitenplus
  module Tools
    # move_ticket on MCP+: moves ONE ticket into another project, the write the
    # REST endpoint POST /api/plus/v1/tickets/:id/move makes. The rule is
    # Zeitenplus::Tickets::MoveRequest, shared with REST; here stay only the
    # arguments, the rights and the texts.
    #
    # The source is addressed through the MCP project gate (project_id, injected
    # by the seam) plus either ticket_id or the ticket number users see ("187",
    # "#187"). The target is a project of the same organisation inside the
    # token's reach and writable by the token owner; anything else answers like a
    # missing project, so the tool tells no existence.
    #
    # Passing dry_run: true returns the mover's impact and writes nothing. The
    # ticket itself (a hierarchy or the number race) is refused with the mover's
    # codes, never with an exception's text.
    #
    # Mutating: a read-only token never sees it (the MCP+ dispatcher hides it and
    # Mcp::ToolCall refuses it). Record-mode: the ticket is authorized with
    # :show? and :move? before the write, so the D7 tripwire stays armed.
    class MoveTicket < Base
      ARGUMENTS = %i[ticket_id number target_project_id dry_run].freeze
      MOVE_FAILED = 'the ticket could not be moved'

      def self.authorization_mode
        :record
      end

      def self.mutating?
        true
      end

      def self.requires_actor?
        true
      end

      def self.tool_name
        'move_ticket'
      end

      def self.foreign_text
        "the ticket's title, the names of people and project names"
      end

      def self.description
        'Moves ONE ticket into another project of the same organisation. Address the ticket by ' \
          'ticket_id (UUID) or by number (the "#187" users see, unique within the project); ' \
          'ticket_id wins when both are given. The source project is project_id. target_project_id ' \
          'must be a project the token reaches and you may write. Returns the moved ticket with its ' \
          'new number and new project; time entries on the ticket move with it. A ticket with ' \
          'sub-tasks or a parent ticket is refused. With dry_run: true only the impact is returned ' \
          'and nothing is written.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            ticket_id: { type: 'string', description: 'UUID of the ticket to move. Wins over number.' },
            number: { type: 'string',
                      description: 'Ticket number as shown in the app, e.g. "187" or "#187". ' \
                                   'Unique within the source project.' },
            target_project_id: { type: 'string', description: 'UUID of the project to move the ticket into.' },
            dry_run: { type: 'boolean',
                       description: 'Return the move impact (new number, lost assignments and ' \
                                    'subscriptions, time entries) without moving. Default false.' }
          },
          required: %w[target_project_id]
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'project context missing') if context.project.nil?

        args = symbolized(args)
        refusal = invalid_arguments(args)
        return refusal if refusal

        ticket = resolve_ticket(args, context)
        return ticket if ticket.is_a?(::Lalabase::Tools::Result)

        authorize!(context, ticket, :show?)
        authorize!(context, ticket, :move?)

        request = Zeitenplus::Tickets::MoveRequest.new(
          ticket: ticket, target_project_id: args[:target_project_id],
          current_user: context.actor, reach: context.token&.reach
        )
        return no_target if request.target_project.nil?
        return no_target unless writable?(context, request.target_project)

        outcome = args[:dry_run] ? request.preflight : request.call
        outcome.success? ? answer(context, outcome, dry_run: args[:dry_run]) : refuse(outcome.failure)
      end

      def self.invalid_arguments(args)
        unknown = args.keys - ARGUMENTS
        return ::Lalabase::Tools::Result.invalid_input("unknown arguments: #{unknown.join(', ')}") if unknown.any?
        return ::Lalabase::Tools::Result.invalid_input('target_project_id is required') if args[:target_project_id].blank?
        return ::Lalabase::Tools::Result.invalid_input('invalid target_project_id format') unless Lalabase::Uuid.valid?(args[:target_project_id])
        return ::Lalabase::Tools::Result.invalid_input('dry_run must be true or false') unless [nil, true, false].include?(args[:dry_run])

        nil
      end
      private_class_method :invalid_arguments

      # ticket_id wins, as in get_ticket: it is the exact address. A number is
      # resolved inside the gated source project, so a sibling project's "#1" is
      # never meant. Missing, unreadable and out-of-reach all answer one empty
      # result.
      def self.resolve_ticket(args, context)
        if args[:ticket_id].present?
          id = args[:ticket_id].to_s.strip
          return ::Lalabase::Tools::Result.invalid_input('invalid ticket_id format') unless id.match?(UUID_FORMAT)

          readable(context).find_by(id: id) || no_ticket
        elsif args[:number].present?
          number = ::Lalabase::Tools::TicketNumber.parse(args[:number])
          return ::Lalabase::Tools::Result.invalid_input('invalid number (expected a ticket number like 187 or "#187")') if number.nil?

          readable(context).find_by(number: number) || no_ticket
        else
          ::Lalabase::Tools::Result.invalid_input('ticket_id or number is required')
        end
      end
      private_class_method :resolve_ticket

      def self.readable(context)
        readable_tickets(context, context.project.tickets)
          .includes(:creator, :assignees, project: :organisation)
      end
      private_class_method :readable

      def self.writable?(context, project)
        ProjectPolicy.new(context.actor, project).area_access?(:tickets, :write)
      end
      private_class_method :writable?

      def self.answer(context, outcome, dry_run:)
        if dry_run
          return json_result(outcome.impact.merge(dry_run: true,
                                                  target_project: project_row(outcome.target_project)))
        end

        ticket = outcome.ticket
        json_result(
          ::Tickets::Serializer.new(current_user: context.actor).summary(ticket)
            .merge(project: project_row(ticket.project))
        )
      end
      private_class_method :answer

      def self.project_row(project)
        { id: project.id, name: project.name }
      end
      private_class_method :project_row

      def self.refuse(failure)
        message = if Zeitenplus::Tickets::MoveRequest::REFUSALS.include?(failure)
                    I18n.t("zeitenplus.move_ticket.#{failure}")
                  else
                    MOVE_FAILED
                  end
        ::Lalabase::Tools::Result.refused(message, reason: failure)
      end
      private_class_method :refuse

      def self.no_ticket
        ::Lalabase::Tools::Result.new(content: 'No ticket found.', kind: :empty)
      end
      private_class_method :no_ticket

      def self.no_target
        ::Lalabase::Tools::Result.new(content: 'No project found.', kind: :empty)
      end
      private_class_method :no_target
    end
  end
end
