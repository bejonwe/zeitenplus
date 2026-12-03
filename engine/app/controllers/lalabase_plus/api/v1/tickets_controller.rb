# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # POST /api/plus/v1/projects/:project_id/tickets (R7): the core create
      # fields plus assignee_ids, status and tags. The rule is
      # LalabasePlus::Tickets::CreateWithExtras, shared with the MCP+ tool
      # create_ticket_plus; this controller only loads and authorizes the project
      # and words the answer.
      #
      # The lookup is bounded by the token's reach first, so a project of another
      # organisation or outside a project-limited token answers 404 like a missing
      # one. Pundit asks the same :create? on a built ticket the core create asks.
      # The write is announced to Api::V1::Idempotent, so a retried
      # Idempotency-Key replays the first answer instead of creating twice.
      class TicketsController < BaseController
        idempotent :create

        def create
          project = load_project

          with_project_scope(project) do
            authorize project, :show?
            authorize project.tickets.build, :create?

            outcome = LalabasePlus::Tickets::CreateWithExtras.call(
              project: project, actor: current_user, params: create_params
            )
            next render_outcome(outcome) unless outcome.success?

            payload = LalabasePlus::Tickets::CreateWithExtras.payload(outcome.ticket, current_user: current_user)
            render json: { data: payload }, status: :created
          end
        end

        private

        def load_project
          raise ActiveRecord::RecordNotFound if params[:project_id].blank?

          project = ActsAsTenant.without_tenant { Project.find_by(id: params[:project_id]) }
          raise ActiveRecord::RecordNotFound if project.nil?

          project
        end

        # The core create whitelist plus the three extras. custom_attributes stays
        # an open hash because it carries the project's own fields.
        def create_params
          @create_params ||= params.require(:ticket).permit(
            :title, :summary, :ticket_type, :description, :parent_id, :status,
            assignee_ids: [], tags: [], custom_attributes: {}
          ).to_h.symbolize_keys
        end

        # A refusal of the extras answers its own code (status_not_allowed,
        # assignee_not_allowed, tag_invalid) as a 422, like the ticket change
        # endpoint answers its refusals. A core create failure keeps the actor's
        # code and messages, as the core create does.
        def render_outcome(outcome)
          return render_refusal(outcome) if %i[status_not_allowed assignee_not_allowed tag_invalid].include?(outcome.failure)

          result = outcome.actor_result
          render_error(error: result&.code || 'validation_failed', errors: outcome.messages,
                       status: :unprocessable_content)
        end

        def render_refusal(outcome)
          render_error(error: outcome.failure, code: 'refused', reason: outcome.failure,
                       errors: outcome.messages, status: :unprocessable_content)
        end
      end
    end
  end
end
