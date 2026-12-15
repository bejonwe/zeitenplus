# frozen_string_literal: true

module Zeitenplus
  module Tools
    # R2 on MCP+: creates a project through the same actor as
    # POST /api/plus/v1/organisations/:id/projects. Token-scoped because the
    # organisation is the address and no project exists yet. Admin (R9): hidden
    # from tools/list without the grant, and refused here again in case a client
    # calls it anyway.
    class CreateProject < Base
      ORGANISATION_NOT_REACHABLE = 'organisation not found or not reachable with this token'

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
        'create_project'
      end

      def self.foreign_text
        'the name of the organisation'
      end

      def self.description
        'Creates a project in an organisation, with the default ticket attributes and smart folders ' \
          'the web form creates. Returns the project as JSON (id, name, description, archived, ' \
          'organisation, created_at, updated_at). An organisation outside this token answers not_found; ' \
          'a token limited to selected projects cannot create one; a name already used in the ' \
          'organisation is refused as name_taken. Needs the organisation admin permission.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            organisation_id: { type: 'string',
                               description: 'UUID of the organisation (list_organisations names them).' },
            name: { type: 'string', description: 'Project name (required, unique in the organisation).' },
            description: { type: 'string', description: 'Optional project description.' }
          },
          required: %w[organisation_id name]
        }
      end

      def self.execute(args:, context:)
        return Result.new(error: 'token context missing') unless token_wide?(context)
        return admin_required unless Zeitenplus::Permissions.admin_writes?(context.token)

        args = symbolized(args)
        organisation = reachable_organisation(args[:organisation_id], context)
        return organisation if organisation.is_a?(Result)
        return project_scoped if context.reach.project_ids_for(organisation.id)

        ActsAsTenant.with_tenant(organisation) do
          authorize!(context, organisation.projects.build, :create?)

          result = Zeitenplus::Actors::CreateProject.call(
            organisation: organisation, current_user: context.actor,
            name: args[:name], description: args[:description]
          )
          return actor_answer(result) unless result.success?

          json_result({ data: Zeitenplus::ProjectPayload.call(result.resource) })
        end
      end

      def self.reachable_organisation(raw, context)
        id = raw.to_s.strip
        return Result.invalid_input("invalid organisation_id #{raw.inspect} (expected a UUID)") unless Lalabase::Uuid.valid?(id)

        organisation = ActsAsTenant.without_tenant { Organisation.find_by(id: id) }
        return organisation if organisation && context.reach.organisation?(organisation.id)

        Result.new(error: ORGANISATION_NOT_REACHABLE, code: :not_found)
      end
      private_class_method :reachable_organisation

      def self.admin_required
        Result.new(error: 'organisation admin permission required', code: :forbidden, reason: :admin_required)
      end

      def self.project_scoped
        Result.refused(I18n.t('zeitenplus.projects.project_scoped'), reason: :project_scoped)
      end

      # The actor's own codes stay machine-readable: name_taken and name_invalid
      # leave as a refusal reason, never as model text.
      def self.actor_answer(result)
        Result.refused(result.errors.join(', '), reason: result.code)
      end
      private_class_method :admin_required, :project_scoped, :actor_answer
    end
  end
end
