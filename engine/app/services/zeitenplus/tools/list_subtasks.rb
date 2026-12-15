# frozen_string_literal: true

module Zeitenplus
  module Tools
    # list_subtasks on MCP+: lists a ticket's direct sub-tasks (ordered by
    # number) along with per-child sub-task counts, parent progress, ancestor
    # trail, and pagination meta. Delegates to Zeitenplus::Tickets::SubtasksListing
    # (shared with GET /api/plus/v1/tickets/:id/subtasks) so REST+ and MCP+
    # cannot drift.
    #
    # Project-scoped and read-only (available to both read-only and write tokens).
    # Record-mode: the parent ticket is looked up through Base.readable_tickets
    # and authorized :show? before listing, so missing, foreign-project,
    # unreadable and out-of-reach tickets all answer the same empty result.
    class ListSubtasks < Base
      ARGUMENTS = %i[ticket_id number page per_page].freeze

      def self.requires_actor?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.tool_name
        'list_subtasks'
      end

      def self.foreign_text
        'ticket titles and the names of people'
      end

      def self.description
        'Lists a ticket\'s direct sub-tasks as JSON, ordered by ticket number. Address the ' \
          'parent ticket by ticket_id (UUID) or by number ("187" or "#187" within the scoped ' \
          'project); ticket_id wins when both are given. Returns direct sub-tasks in data (each ' \
          'with its own nested subtasks counts) plus meta containing the parent ticket, ' \
          'ancestors (root to direct parent), progress (done, total, percent), and pagination ' \
          '(page, per_page, total). Supports page and per_page (max ' \
          "#{Zeitenplus::Tickets::SubtasksListing::MAX_PER_PAGE})."
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            ticket_id: { type: 'string', description: 'UUID of the parent ticket. Wins over number if both are given.' },
            number: { type: 'string',
                      description: 'Ticket number as shown in the app, e.g. "187" or "#187". ' \
                                   'Unique within the project.' },
            page: { type: 'integer', description: 'Page number, 1-based.' },
            per_page: { type: 'integer',
                        description: "Items per page (max #{Zeitenplus::Tickets::SubtasksListing::MAX_PER_PAGE})." }
          },
          required: []
        }
      end

      def self.execute(args:, context:)
        return Result.new(error: 'project context missing') if context.project.nil?

        args = symbolized(args)
        unknown = args.keys - ARGUMENTS
        return Result.invalid_input("unknown arguments: #{unknown.join(', ')}") if unknown.any?

        ticket = resolve_ticket(args, context)
        return ticket if ticket.is_a?(Result)

        authorize!(context, ticket, :show?)

        result = Zeitenplus::Tickets::SubtasksListing.call(
          ticket: ticket,
          current_user: context.actor,
          token: context.token,
          page: args[:page],
          per_page: args[:per_page]
        )
        json_result(Zeitenplus::Tickets::SubtasksListing.payload(result, current_user: context.actor))
      rescue ListPaging::InvalidArgument => e
        Result.invalid_input(e.message)
      end

      def self.resolve_ticket(args, context)
        if args[:ticket_id].present?
          id = args[:ticket_id].to_s.strip
          return Result.invalid_input('invalid ticket_id format') unless id.match?(UUID_FORMAT)

          readable(context).find_by(id: id) || no_ticket
        elsif args[:number].present?
          number = ::Lalabase::Tools::TicketNumber.parse(args[:number])
          return Result.invalid_input('invalid number (expected a ticket number like 187 or "#187")') if number.nil?

          readable(context).find_by(number: number) || no_ticket
        else
          Result.invalid_input('ticket_id or number is required')
        end
      end
      private_class_method :resolve_ticket

      def self.readable(context)
        readable_tickets(context, context.project.tickets).includes(project: :organisation)
      end
      private_class_method :readable

      def self.no_ticket
        Result.new(content: 'No ticket found.', kind: :empty)
      end
      private_class_method :no_ticket
    end
  end
end
