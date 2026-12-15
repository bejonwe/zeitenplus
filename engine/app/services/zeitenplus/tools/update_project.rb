# frozen_string_literal: true

module Zeitenplus
  module Tools
    # R2 on MCP+: changes a project's name or description through the same actor
    # as PATCH /api/plus/v1/projects/:id. Token-scoped: the project is looked up
    # by id and bounded by the token's reach, then by the user's own policy.
    # Admin (R9): hidden without the grant and refused here as well.
    class UpdateProject < Base
      def self.scope_mode
        :token
      end

      def self.authorization_mode
        :record
      end

      def self.requires_actor?
        true
      end

      def self.mutating?
        true
      end

      def self.admin?
        true
      end

      def self.tool_name
        'update_project'
      end

      def self.foreign_text
        "the project's name and description, and the name of the organisation"
      end

      def self.description
        'Changes a project name or description (at least one). Returns the project as JSON in the ' \
          'shape of list_projects. A project outside this token answers not_found; a name already used ' \
          'in the organisation is refused as name_taken. Needs the organisation admin permission.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            project_id: { type: 'string', description: 'UUID of the project (list_projects names them).' },
            name: { type: 'string', description: 'New project name, unique in the organisation.' },
            description: { type: 'string', description: 'New description (empty string clears it).' }
          },
          required: %w[project_id]
        }
      end

      def self.execute(args:, context:)
        return Result.new(error: 'token context missing') unless token_wide?(context)
        return admin_required unless Zeitenplus::Permissions.admin_writes?(context.token)

        args = symbolized(args)
        project = reachable_project(args[:project_id], context)
        return project if project.is_a?(Result)

        ActsAsTenant.with_tenant(project.organisation) do
          authorize!(context, project, :update?)

          attributes = args.slice(:name, :description)
          return Result.invalid_input('name or description is required') if attributes.empty?

          result = Zeitenplus::Actors::UpdateProject.call(
            project: project, current_user: context.actor, attributes: attributes
          )
          return actor_answer(result) unless result.success?

          json_result({ data: Zeitenplus::ProjectPayload.call(result.resource) })
        end
      end

      def self.reachable_project(raw, context)
        id = raw.to_s.strip
        return Result.invalid_input("invalid project_id #{raw.inspect} (expected a UUID)") unless Lalabase::Uuid.valid?(id)

        project = ActsAsTenant.without_tenant { Project.find_by(id: id) }
        return project if project && context.reach.project?(project)

        Result.new(error: 'Project not found or not accessible.', code: :not_found)
      end
      private_class_method :reachable_project

      def self.admin_required
        Result.new(error: 'organisation admin permission required', code: :forbidden, reason: :admin_required)
      end

      def self.actor_answer(result)
        Result.refused(result.errors.join(', '), reason: result.code)
      end
      private_class_method :admin_required, :actor_answer
    end
  end
end
