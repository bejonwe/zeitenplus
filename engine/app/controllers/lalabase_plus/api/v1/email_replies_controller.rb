# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # POST /api/plus/v1/tickets/:ticket_id/email_replies
      #
      # Writes the comment marked as sent by email and enqueues the signed
      # webhook n8n sends it with. The rule object is
      # LalabasePlus::Tickets::EmailReply, shared with the MCP tool
      # reply_by_email, so the two surfaces cannot drift.
      #
      # A missing webhook configuration is answered BEFORE anything is written:
      # 503 with code webhook_not_configured.
      class EmailRepliesController < BaseController
        include ::Api::V1::ReadableTicket

        REFUSALS = %i[webhook_not_configured body_empty format_not_string format_unknown
                      body_invalid_utf8 body_nul].freeze

        idempotent :create

        def create
          with_readable_ticket(params[:ticket_id]) do |ticket|
            authorize ticket, :update?

            reply = LalabasePlus::Tickets::EmailReply.new(
              ticket: ticket, current_user: current_user, body: params[:body],
              format: params[:format].presence || 'plain',
              customer_description: params[:customer_description]
            )
            next render_refusal(reply.refusal) if reply.refusal

            post = reply.build_post
            authorize post, :create?

            outcome = reply.save
            if outcome.success?
              render json: { data: serialize(outcome) }, status: :created
            else
              render_outcome_failure(outcome)
            end
          end
        end

        private

        def serialize(outcome)
          post = outcome.post
          {
            id: post.id,
            ticket_id: post.ticket_id,
            body_text: post.plain_text_version,
            is_private: post.is_private?,
            created_at: post.created_at.iso8601,
            webhook: { enqueued: true, payload: outcome.payload }
          }
        end

        def render_refusal(refusal)
          if refusal == :webhook_not_configured
            return render_error(error: 'service_unavailable', code: 'webhook_not_configured',
                                message: I18n.t('lalabase_plus.errors.webhook_not_configured'),
                                status: :service_unavailable)
          end

          render_error(error: 'validation_failed', errors: [I18n.t("services.post_comment.#{refusal}")],
                       status: :unprocessable_entity)
        end

        # Only a failure before the comment reached the transaction boundary gets
        # here; an unexpected failure keeps the fixed 500 of the core comment
        # endpoint, without the exception's text.
        def render_outcome_failure(outcome)
          return render_error(error: 'internal_error', status: :internal_server_error) if outcome.code == :internal_error

          render_error(error: 'validation_failed', errors: outcome.errors, status: :unprocessable_entity)
        end
      end
    end
  end
end
