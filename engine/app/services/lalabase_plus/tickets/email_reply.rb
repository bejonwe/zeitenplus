# frozen_string_literal: true

module LalabasePlus
  module Tickets
    # R8 option A: a reply sent by email.
    #
    # The comment itself is the core's: Posts::Comment parse/build/save, so the
    # web, REST and MCP write paths carry the same activity, notifications and
    # embedding. What this object adds is the email half:
    #   * the locale marker that says the comment was sent by email,
    #   * the optional customer description above the message body,
    #   * the signed webhook to n8n, enqueued after the comment is written.
    #
    # Rights stay with the callers: the controller and the MCP tool authorize
    # the ticket (:show?, :update?) and the unsaved comment (:create?) between
    # `build_post` and `save`.
    #
    # `refusal` is checked before anything is built. A missing webhook
    # configuration is a refusal (the caller answers 503), so no comment is
    # written that could never reach the customer.
    class EmailReply
      URL_KEY = 'PLUS_N8N_EMAIL_WEBHOOK_URL'
      SECRET_KEY = 'PLUS_WEBHOOK_SECRET'
      MARKER_KEY = 'lalabase_plus.email_replies.sent_by_email'
      EMAIL_MESSAGE_ID_KIND = 'email_message_id'

      Outcome = Struct.new(:success, :post, :payload, :code, :errors, keyword_init: true) do
        def success? = success
      end

      def self.configured?(env = ENV)
        env[URL_KEY].to_s.strip.present? && env[SECRET_KEY].to_s.present?
      end

      def self.call(**kwargs)
        new(**kwargs).call
      end

      def initialize(ticket:, current_user:, body:, format: 'plain', customer_description: nil)
        @ticket = ticket
        @current_user = current_user
        @body = body
        @format = format.presence || 'plain'
        @customer_description = customer_description.to_s.strip.presence
        @comment = ::Posts::Comment.parse(body: composed_body, format: @format)
      end

      # @return [Symbol, nil] :webhook_not_configured or a Posts::Comment refusal
      def refusal
        return :webhook_not_configured unless self.class.configured?
        return :body_empty if @body.to_s.strip.empty?

        @comment.refusal
      end

      def build_post
        @post = @comment.build(ticket: @ticket, current_user: @current_user)
      end

      def save
        raise ArgumentError, 'build the reply before saving it' if @post.nil?
        return Outcome.new(success: false, post: @post, code: :not_ready, errors: []) if refusal

        result = nil
        payload = nil
        ActiveRecord::Base.transaction do
          result = @comment.save
          raise ActiveRecord::Rollback unless result.success?

          payload = webhook_payload(result.resource)
          LalabasePlus::EmailWebhookJob.perform_later(payload)
        end

        return Outcome.new(success: false, post: result.resource, code: result.code, errors: result.errors) unless result.success?

        Outcome.new(success: true, post: result.resource, payload: payload, code: :ok, errors: [])
      end

      # Everything n8n needs to send the mail. The sender is the ticket
      # creator's address: the core has no separate requester field, so this is
      # the fallback the requirement names. `last_inbound_message_id` is the
      # Message-ID of the newest inbound mail on this ticket (ticket row or one
      # of its comments) and becomes In-Reply-To / References in n8n.
      def webhook_payload(post)
        {
          'event' => 'email_reply',
          'ticket_id' => @ticket.id,
          'ticket_number' => @ticket.number,
          'project_id' => @ticket.project_id,
          'project_name' => @ticket.project&.name,
          'comment_id' => post.id,
          'sender_email' => @ticket.creator&.email,
          'last_inbound_message_id' => ExternalRefs::Latest.call(ticket: @ticket, kind: EMAIL_MESSAGE_ID_KIND)
        }
      end

      private

      # The marker is part of the stored comment, not only of the webhook, so
      # every reader of the ticket sees how the reply left. The optional
      # customer description sits between marker and body.
      def composed_body
        [I18n.t(MARKER_KEY), @customer_description, @body].compact_blank.join("\n\n")
      end
    end
  end
end
