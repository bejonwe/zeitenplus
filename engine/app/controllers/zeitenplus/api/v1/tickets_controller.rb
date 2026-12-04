# frozen_string_literal: true

module Zeitenplus
  module Api
    module V1
      # The plus ticket endpoints that extend the core ticket surface:
      #
      #   POST /api/plus/v1/projects/:project_id/tickets  (R7 create with extras)
      #   GET  /api/plus/v1/tickets/:id/subtasks          (direct sub-tasks & progress)
      #   GET  /api/plus/v1/tickets/:id/move_preflight    (R5 move impact)
      #   POST /api/plus/v1/tickets/:id/move              (R5 move)
      #
      # Both share one rule object with MCP+: CreateWithExtras for the create,
      # SubtasksListing for sub-tasks, MoveRequest for the move. The move uses the
      # source lookup of the core API (Api::V1::ReadableTicket) and the web move's
      # policy checks (TicketPolicy#move?, then ProjectPolicy#area_access?(:tickets, :write)
      # on the target); a target the token does not reach, one of another
      # organisation, one the caller may not write and one that does not exist all
      # answer 404.
      class TicketsController < BaseController
        include ::Api::V1::ReadableTicket

        idempotent :create, :move

        # A failure of the move rule. :conflict keeps the core ticket API's 409;
        # a failure the rule does not name is an unexpected actor error and keeps
        # the core's 500.
        FAILURE_STATUS = { conflict: :conflict, internal_error: :internal_server_error }.freeze
        REFUSAL_FAILURES = %i[
          status_not_allowed assignee_not_allowed tag_invalid external_ref_invalid parent_not_found parent_mismatch
        ].freeze

        # POST /api/plus/v1/projects/:project_id/tickets
        def create
          project = load_project

          with_project_scope(project) do
            authorize project, :show?
            authorize project.tickets.build, :create?

            outcome = Zeitenplus::Tickets::CreateWithExtras.call(
              project: project, actor: current_user, params: create_params, token: current_token
            )
            next render_outcome(outcome) unless outcome.success?

            payload = Zeitenplus::Tickets::CreateWithExtras.payload(outcome.ticket, current_user: current_user)
            render json: { data: payload }, status: :created
          end
        end

        # GET /api/plus/v1/tickets/:id/subtasks
        def subtasks
          with_readable_ticket(params[:id]) do |ticket, _project|
            result = Zeitenplus::Tickets::SubtasksListing.call(
              ticket: ticket, current_user: current_user, token: current_token,
              page: params[:page], per_page: params[:per_page]
            )
            render json: Zeitenplus::Tickets::SubtasksListing.payload(result, current_user: current_user)
          end
        end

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

        def load_project
          raise ActiveRecord::RecordNotFound if params[:project_id].blank?

          project = ActsAsTenant.without_tenant { Project.find_by(id: params[:project_id]) }
          raise ActiveRecord::RecordNotFound if project.nil?

          project
        end

        # The core create whitelist plus the extras. custom_attributes stays an
        # open hash because it carries the project's own fields; parent_id is
        # preserved raw when present so non-scalar values are refused cleanly
        # instead of being silently dropped by strong parameters.
        def create_params
          @create_params ||= begin
            input = params.require(:ticket)
            raise ActionController::ParameterMissing, :ticket unless input.is_a?(ActionController::Parameters)

            permitted = input.permit(
              :title, :summary, :ticket_type, :description, :parent_id, :status,
              assignee_ids: [], tags: [], custom_attributes: {}, external_refs: %i[kind value]
            ).to_h.symbolize_keys
            permitted[:parent_id] = input[:parent_id] if input.key?(:parent_id)
            permitted
          end
        end

        # A refusal of the extras answers its own code as a 422, like the ticket
        # change endpoint answers its refusals. A malformed parent_id is
        # invalid_input; a core create failure keeps the actor's code and
        # messages, as the core create does.
        def render_outcome(outcome)
          if outcome.failure == :parent_invalid
            return render_error(error: 'invalid_input', code: 'invalid_input',
                                message: outcome.messages.first, errors: outcome.messages,
                                status: :unprocessable_content)
          end
          return render_refusal(outcome) if REFUSAL_FAILURES.include?(outcome.failure)

          result = outcome.actor_result
          render_error(error: result&.code || 'validation_failed', errors: outcome.messages,
                       status: :unprocessable_content)
        end

        def render_refusal(outcome)
          render_error(error: outcome.failure, code: 'refused', reason: outcome.failure,
                       errors: outcome.messages, status: :unprocessable_content)
        end

        # nil when the parameter names nothing. A separate answer from an
        # unreachable target: this one is the request's mistake (400), not a
        # record the caller may not see (404).
        def move_request(ticket)
          target_project_id = params[:target_project_id].to_s
          return nil if target_project_id.blank?

          Zeitenplus::Tickets::MoveRequest.new(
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
          return I18n.t('zeitenplus.move_ticket.failed') unless outcome.refused?

          I18n.t("zeitenplus.move_ticket.#{outcome.failure}")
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
