# frozen_string_literal: true

module Zeitenplus
  module Tools
    # create_ticket_plus on MCP+ (R7): creates a ticket in the scoped project with
    # assignees, an initial status and tags in one call. The rule is
    # Zeitenplus::Tickets::CreateWithExtras, the same object
    # POST /api/plus/v1/projects/:project_id/tickets calls, so the two surfaces
    # cannot drift.
    #
    # Project-scoped: the core MCP seam gates project_id on the token's reach and
    # access before this tool runs. Record-mode: the built ticket is authorized
    # :create? before the write, as the core create_ticket does, so the tripwire
    # stays armed. Mutating (D3): a read-only token never reaches it, and the MCP+
    # dispatcher hides it from such a token's tool list.
    class CreateTicketPlus < Base
      ARGUMENTS = %i[title description summary ticket_type parent_id assignee_ids status tags external_refs].freeze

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
        'create_ticket_plus'
      end

      def self.foreign_text
        'ticket titles, tag names and the names of people'
      end

      def self.description
        'Creates a ticket in the project with optional parent_id (to create a sub-task), ' \
          'assignees, an initial status and tags in ONE call. Requires a title; ticket_type ' \
          'defaults to "support". assignee_ids take UUIDs or "me"; status is one of the project ' \
          'status keys; tags are names (created on first use). A status, assignee, parent_id or ' \
          'tag the project does not allow is refused and nothing is created. Returns the ticket ' \
          'summary (id, number, title, status, parent_id, assignees, tags).'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            title: { type: 'string',
                     description: "Ticket title (required), one line, at most #{::Ticket::TITLE_MAX_LENGTH} characters." },
            description: { type: 'string', description: 'Ticket body / description.' },
            ticket_type: { type: 'string', description: 'Ticket type, defaults to "support".' },
            summary: { type: 'string', description: 'Short one-line summary.' },
            parent_id: {
              type: 'string',
              description: 'UUID of a parent ticket in the same project, to create this ticket as a sub-task.'
            },
            assignee_ids: {
              type: 'array', items: { type: 'string' },
              description: 'People to assign: user UUIDs, or "me" for the token owner.'
            },
            status: { type: 'string',
                      description: 'Initial status key, one of the project’s status options.' },
            tags: {
              type: 'array', items: { type: 'string' },
              description: 'Tag names to set. Existing tags and new ones are both allowed.'
            },
            external_refs: {
              type: 'array',
              items: { type: 'object', properties: { kind: { type: 'string' }, value: { type: 'string' } },
                       required: %w[kind value] },
              description: 'External identifiers to store on the ticket (e.g. an email Message-ID). ' \
                           'A value that already exists answers with the ticket that carries it instead of creating another.'
            }
          },
          required: ['title']
        }
      end

      def self.execute(args:, context:)
        return Result.new(error: 'project context missing') if context.project.nil?

        args = symbolized(args)
        unknown = args.keys - ARGUMENTS
        return Result.invalid_input("unknown arguments: #{unknown.join(', ')}") if unknown.any?

        authorize!(context, context.project.tickets.build, :create?)

        outcome = Zeitenplus::Tickets::CreateWithExtras.call(
          project: context.project, actor: context.actor, params: args, token: context.token
        )
        return refusal(outcome) unless outcome.success?

        json_result(Zeitenplus::Tickets::CreateWithExtras.payload(outcome.ticket, current_user: context.actor))
      end

      # The extras keep their own refusal reason (parent_not_found, parent_mismatch,
      # status_not_allowed, assignee_not_allowed, tag_invalid, external_ref_invalid),
      # while malformed parent_id returns invalid_input. A core create failure keeps
      # the core's wording, as create_ticket does, and never an exception's text.
      def self.refusal(outcome)
        case outcome.failure
        when :parent_invalid
          Result.invalid_input(outcome.messages.join(', '))
        when :status_not_allowed, :assignee_not_allowed, :tag_invalid, :external_ref_invalid, :parent_not_found,
             :parent_mismatch
          Result.refused(outcome.messages.join(', '), reason: outcome.failure)
        else
          Result.refused("create failed: #{Array(outcome.messages).join(', ')}",
                         reason: outcome.actor_result&.code || :validation_failed)
        end
      end
      private_class_method :refusal
    end
  end
end
