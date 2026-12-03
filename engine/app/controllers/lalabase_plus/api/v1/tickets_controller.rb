# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # R5 — the ticket move over REST. Both actions use the same rule object as
      # MCP+ move_ticket (LalabasePlus::Tickets::MoveRequest), the source lookup
      # of the core API (Api::V1::ReadableTicket) and the web move's policy
      # checks (TicketPolicy#move?, then ProjectPolicy#area_access?(:tickets,
      # :write) on the target).
      #
      # A target the token does not reach, a target of another organisation, a
      # target the caller may not write and a target that does not exist all
      # answer 404: none of them tells the caller the project is there.
      class TicketsController < BaseController
        include ::Api::V1::ReadableTicket

        idempotent :move

        # A failure of the move rule. :conflict keeps the core ticket API's 409;
        # a failure the rule does not name is an unexpected actor error and keeps
        # the core's 500.
        FAILURE_STATUS = { conflict: :conflict, internal_error: :internal_server_error }.freeze

        # GET /api/plus/v1/tickets/:id/move_preflight?target_project_id=…
        def move_preflight
          with_readable_ticket(params[:id]) do |ticket, _project|
            authorize ticket, :move?

            request = move_request(ticket)
            return render_missing_target if request.nil?

            raise ActiveRecord::RecordNotFound if request.target_project.nil?

            authorize_target!(request.target_project)
            outcome = request.preflight
            return render_move_failure(outcome) unless outcome.success?

            render json: { data: outcome.impact }
          end
        end

        # POST /api/plus/v1/tickets/:id/move { target_project_id }
        def move
          with_readable_ticket(params[:id]) do |ticket, _project|
            authorize ticket, :move?

            request = move_request(ticket)
            return render_missing_target if request.nil?

            raise ActiveRecord::RecordNotFound if request.target_project.nil?

            authorize_target!(request.target_project)
            outcome = request.call
            return render_move_failure(outcome) unless outcome.success?

            render json: { data: moved_ticket(outcome.ticket) }
          end
        end

        private

        # nil when the parameter names nothing. A separate answer from an
        # unreachable target: this one is the request's mistake (400), not a
        # record the caller may not see (404).
        def move_request(ticket)
          target_project_id = params[:target_project_id].to_s
          return nil if target_project_id.blank?

          LalabasePlus::Tickets::MoveRequest.new(
            ticket: ticket, target_project_id: target_project_id,
            current_user: current_user, reach: current_token.reach
          )
        end

        def render_missing_target
          render_error(error: 'bad_request', code: 'invalid_input',
                       message: 'target_project_id is required', status: :bad_request)
        end

        def authorize_target!(project)
          return if ProjectPolicy.new(current_user, project).area_access?(:tickets, :write)

          raise ActiveRecord::RecordNotFound
        end

        def render_move_failure(outcome)
          render_error(error: outcome.failure, errors: [move_failure_message(outcome)],
                       status: FAILURE_STATUS.fetch(outcome.failure, :unprocessable_entity))
        end

        def move_failure_message(outcome)
          return I18n.t('lalabase_plus.move_ticket.failed') unless outcome.refused?

          I18n.t("lalabase_plus.move_ticket.#{outcome.failure}")
        end

        # The moved ticket with its new number and its new project, in the
        # summary shape the core ticket API and MCP+ get_ticket share.
        def moved_ticket(ticket)
          ticket_serializer.summary(ticket).merge(
            project: { id: ticket.project_id, name: ticket.project&.name }
          )
        end

        def ticket_serializer
          @ticket_serializer ||= ::Tickets::Serializer.new(current_user: current_user)
        end
      end
    end
  end
end
