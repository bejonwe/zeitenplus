# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # R2: project configuration through /api/plus/v1.
      #
      # POST /api/plus/v1/organisations/:organisation_id/projects
      # PATCH /api/plus/v1/projects/:id
      #
      # Both are organisation admin writes (R9): the before_action asks for the
      # plus grant on top of the token's write flag, then Pundit asks the user's
      # own policy. Every lookup is bounded by the token's reach first, so an
      # organisation or project outside it answers 404 like a missing one. A
      # token narrowed to specific projects may not create one: its reach says
      # which projects it sees, not that it may add new ones.
      class ProjectsController < BaseController
        idempotent :create, :update

        before_action :require_admin_writes!

        def create
          organisation = load_organisation

          with_organisation_scope(organisation) do
            return render_project_scoped if project_scoped?(organisation)

            project = organisation.projects.build
            authorize project, :create?

            result = LalabasePlus::Actors::CreateProject.call(
              organisation: organisation,
              current_user: current_user,
              name: create_params[:name],
              description: create_params[:description],
              create_default_attributes: create_default_attributes?
            )

            next render_actor_failure(result) unless result.success?

            render json: { data: LalabasePlus::ProjectPayload.call(result.resource) }, status: :created
          end
        end

        def update
          project = load_project

          with_project_scope(project) do
            authorize project, :update?

            result = LalabasePlus::Actors::UpdateProject.call(
              project: project, current_user: current_user, attributes: update_params
            )

            next render_actor_failure(result) unless result.success?

            render json: { data: LalabasePlus::ProjectPayload.call(result.resource) }
          end
        end

        private

        def load_organisation
          raise ActiveRecord::RecordNotFound if params[:organisation_id].blank?

          organisation = ActsAsTenant.without_tenant { Organisation.find_by(id: params[:organisation_id]) }
          raise ActiveRecord::RecordNotFound if organisation.nil?

          organisation
        end

        def load_project
          raise ActiveRecord::RecordNotFound if params[:id].blank?

          project = ActsAsTenant.without_tenant { Project.find_by(id: params[:id]) }
          raise ActiveRecord::RecordNotFound if project.nil?

          project
        end

        # nil means every project of the organisation; an Array means the token is
        # narrowed to those, and cannot name a project that does not exist yet.
        def project_scoped?(organisation)
          !current_token.reach.project_ids_for(organisation.id).nil?
        end

        def render_project_scoped
          # Decided before any record exists, like the before_action refusals; the
          # Pundit tripwire would otherwise fire on this answered request.
          skip_authorization
          render_error(error: 'forbidden', code: 'project_scoped', status: :forbidden)
        end

        def create_params
          @create_params ||= params.require(:project).permit(:name, :description, :create_default_attributes)
        end

        # The API default is true, as the web form's checked box is. An explicit
        # false (or a value Rails reads as false) skips both default services.
        def create_default_attributes?
          raw = create_params[:create_default_attributes]
          return true if raw.nil?

          ActiveModel::Type::Boolean.new.cast(raw) == true
        end

        def update_params
          @update_params ||= params.require(:project).permit(:name, :description).to_h.symbolize_keys
        end

        # A coded refusal from the actor (name_taken, name_invalid), never the
        # model's own message. The `error` field carries the code, as the core
        # ticket writes do, and ErrorBody adds it as the refusal reason.
        def render_actor_failure(result)
          render_error(error: result.code, errors: result.errors, status: :unprocessable_entity)
        end
      end
    end
  end
end
