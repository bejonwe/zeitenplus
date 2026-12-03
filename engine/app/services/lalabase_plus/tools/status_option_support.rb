# frozen_string_literal: true

module LalabasePlus
  module Tools
    # Shared reach and permission helpers for the R3 status-option tools. Both
    # are token-scoped (apply_to_all_projects needs the token's whole reach), so
    # they resolve every project themselves and ask the actor's ProjectPolicy for
    # the write right. The R9 admin gate is explicit in the tools as well as in
    # the dispatcher's list: a direct caller cannot skip it.
    module StatusOptionSupport
      ADMIN_REQUIRED = 'organisation admin permission required'
      PROJECT_REQUIRED = 'project_id is required unless apply_to_all_projects is true'
      PROJECT_NOT_FOUND = 'Project not found or not accessible.'
      NO_STATUS_FIELD = 'this project has no status field'

      module_function

      def admin_allowed?(context)
        context.token.present? && LalabasePlus::Permissions.admin_writes?(context.token)
      end

      def forbidden
        ::Lalabase::Tools::Result.new(error: 'Not authorized.', code: :forbidden)
      end

      def invalid(message)
        ::Lalabase::Tools::Result.invalid_input(message)
      end

      def project_not_found
        ::Lalabase::Tools::Result.new(content: PROJECT_NOT_FOUND, citations: [], kind: :empty)
      end

      def resolve_project(raw, context, message: PROJECT_REQUIRED)
        id = raw.to_s.strip
        return invalid(message) if id.empty?
        return project_not_found unless Lalabase::Uuid.valid?(id)

        project = ActsAsTenant.without_tenant { Project.find_by(id: id) }
        return project_not_found if project.nil?
        return project_not_found unless context.reach&.project?(project)

        project
      end

      # Every project the token reaches: an all-projects organisation contributes
      # all of its projects, a narrowed one only its linked projects.
      def candidate_projects(context)
        return [] if context.reach.nil?

        context.reach.organisation_ids.flat_map do |organisation_id|
          ids = context.reach.project_ids_for(organisation_id)
          scope = ActsAsTenant.without_tenant do
            Project.includes(:organisation, :ticket_attribute_definitions).where(organisation_id: organisation_id)
          end
          scope = scope.where(id: ids) if ids
          scope.order(:name, :id).to_a
        end
      end

      def permitted?(context, project)
        Pundit.policy!(context.actor, project).update?
      rescue Pundit::NotAuthorizedError
        false
      end

      def status_definition(project)
        if project.association(:ticket_attribute_definitions).loaded?
          project.ticket_attribute_definitions.find do |definition|
            definition.active? && definition.name == 'status' && definition.field_type == 'select'
          end
        else
          TicketAttributeDefinition.select_for(project, 'status')
        end
      end

      def definition_payload(definition)
        { id: definition.id, name: definition.name, field_type: definition.field_type,
          options: definition.options }
      end
    end
  end
end
