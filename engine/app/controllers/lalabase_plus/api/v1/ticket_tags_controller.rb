# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # POST /api/plus/v1/tickets/:id/tags — add and/or remove tag names on one
      # ticket (R4 §1). The rule is LalabasePlus::Tickets::TagChange, shared with
      # the MCP+ tool set_ticket_tags; this controller only finds and authorizes
      # the ticket and words the refusals.
      #
      # Missing, foreign and out-of-reach tickets answer the same 404 through the
      # core read gate; a ticket the caller may read and not write is the core
      # 403. The write is announced to Api::V1::Idempotent so a retried
      # Idempotency-Key replays the first answer.
      class TicketTagsController < BaseController
        include ::Api::V1::ReadableTicket

        idempotent :update

        def update
          with_readable_ticket(params[:id]) do |ticket, _project|
            authorize ticket, :update?

            change = LalabasePlus::Tickets::TagChange.parse(add: params[:add], remove: params[:remove])
            next render_refusal(change) if change.refused?

            change.write(ticket: ticket, actor: current_user)
            render json: { data: LalabasePlus::Tickets::TagChange.payload(ticket) }
          end
        end

        private

        # A malformed list is bad input; an unusable name is a refusal with the
        # rule's own code (tag_invalid → 422), as the ticket change endpoint
        # answers its refusals.
        def render_refusal(change)
          if change.refusal == :not_a_list
            render_error(error: 'invalid_input', code: 'invalid_input', message: change.message,
                         status: :unprocessable_content)
          else
            render_error(error: 'tag_invalid', code: 'refused', reason: 'tag_invalid',
                         errors: [change.message], status: :unprocessable_content)
          end
        end
      end
    end
  end
end
