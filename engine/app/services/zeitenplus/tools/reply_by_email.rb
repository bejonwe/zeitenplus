# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ `reply_by_email`: writes a comment marked as sent by email and fires
    # the signed n8n webhook, through the SAME rule object as
    # POST /api/plus/v1/tickets/:id/email_replies
    # (Zeitenplus::Tickets::EmailReply). REST and MCP cannot drift.
    #
    # The ticket is named by id or by its number inside the scoped project; an
    # unreadable ticket answers like a missing one. Mutating, record-mode:
    # authorizes the ticket and the unsaved comment, or the D7 tripwire fires.
    class ReplyByEmail < Base
      REFUSAL_TEXT = {
        format_not_string: 'format must be a string',
        format_unknown: "format must be #{::Posts::Comment::FORMATS.join(' or ')}",
        body_invalid_utf8: 'body must be valid UTF-8',
        body_nul: 'body must not contain NUL bytes',
        body_empty: 'body is required'
      }.freeze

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
        'reply_by_email'
      end

      def self.foreign_text
        'the project name, sender address and inbound email reference'
      end

      def self.description
        'Replies to a ticket by email: writes a comment marked as sent by email and ' \
          'enqueues the signed n8n webhook that sends it to the ticket creator. Name ' \
          'the ticket by ticket_id or by its number in the scoped project. Returns ' \
          'the created comment and the webhook payload.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            ticket_id: { type: 'string', description: 'UUID of the ticket to reply to. Give this or number.' },
            number: { type: 'string', description: 'Ticket number in the scoped project, e.g. "187" or "#187".' },
            body: { type: 'string', description: 'The email text (required).' },
            customer_description: { type: 'string', description: 'Optional short description shown above the message.' },
            format: { type: 'string', enum: ::Posts::Comment::FORMATS,
                      description: 'Body format: plain (default) or html.' }
          },
          required: ['body']
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'project context missing') if context.project.nil?

        args = symbolized(args)
        ticket, refusal = resolve_ticket(args, context)
        return refusal if refusal
        return ::Lalabase::Tools::Result.new(content: 'No ticket found.', citations: [], kind: :empty) if ticket.nil?

        authorize!(context, ticket, :show?)
        authorize!(context, ticket, :update?)

        reply = Zeitenplus::Tickets::EmailReply.new(
          ticket: ticket, current_user: context.actor, body: args[:body],
          format: args[:format].presence || 'plain',
          customer_description: args[:customer_description]
        )
        return refusal_result(reply.refusal) if reply.refusal

        post = reply.build_post
        authorize!(context, post, :create?)

        outcome = reply.save
        return ::Lalabase::Tools::Result.new(error: failure(outcome)) unless outcome.success?

        json_result(payload(outcome))
      end

      def self.resolve_ticket(args, context)
        if args[:ticket_id].present?
          id = args[:ticket_id].to_s.strip
          return [nil, ::Lalabase::Tools::Result.invalid_input('invalid ticket_id format')] unless id.match?(UUID_FORMAT)

          [readable_tickets(context, context.project.tickets).find_by(id: id), nil]
        elsif args[:number].present?
          number = ::Lalabase::Tools::TicketNumber.parse(args[:number])
          return [nil, ::Lalabase::Tools::Result.invalid_input('invalid ticket number')] if number.nil?

          [readable_tickets(context, context.project.tickets).find_by(number: number), nil]
        else
          [nil, ::Lalabase::Tools::Result.invalid_input('ticket_id or number is required')]
        end
      end
      private_class_method :resolve_ticket

      def self.refusal_result(refusal)
        return ::Lalabase::Tools::Result.refused('The email webhook is not configured.', reason: :webhook_not_configured) if
          refusal == :webhook_not_configured

        ::Lalabase::Tools::Result.invalid_input(REFUSAL_TEXT.fetch(refusal, 'invalid reply'))
      end
      private_class_method :refusal_result

      def self.failure(outcome)
        return 'reply failed: unexpected error' if outcome.code == :internal_error

        "reply failed: #{Array(outcome.errors).join(', ')}"
      end
      private_class_method :failure

      def self.payload(outcome)
        post = outcome.post
        {
          ticket_id: post.ticket_id,
          ticket_number: post.ticket&.number,
          comment_id: post.id,
          body_text: post.plain_text_version,
          webhook: { enqueued: true, payload: outcome.payload }
        }
      end
      private_class_method :payload
    end
  end
end
