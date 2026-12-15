# frozen_string_literal: true

module Zeitenplus
  module Tools
    # R3, the common case: add or update one option of a project's `status`
    # select definition (value, label, colour, status System Functions).
    #
    # `apply_to_all_projects: true` runs the same write over every project the
    # token reaches and answers per project. Each project is checked against
    # ProjectPolicy#update?; a project without an active status field, without
    # that right or with a refused write appears in the result list instead of
    # aborting the whole run.
    #
    # Token-scoped (not project-scoped) because of that reach. Admin-only and
    # mutating: MCP+ hides it without the R9 grant or for a read-only token, and
    # the tool checks the grant itself for a direct caller.
    class UpsertStatusOption < Base
      extend StatusOptionSupport

      def self.tool_name
        'upsert_status_option'
      end

      def self.foreign_text
        'project names and status option labels'
      end

      def self.description
        'Adds or updates ONE option (a status) of a project\'s status field: its value key, label, ' \
          'colour and status system functions (is_open, is_in_progress, is_completed, ...). ' \
          'Idempotent: an existing value is updated, not duplicated. With apply_to_all_projects, ' \
          'runs over every project the token reaches and returns one result per project.'
      end

      def self.admin?
        true
      end

      def self.mutating?
        true
      end

      def self.requires_actor?
        true
      end

      def self.scope_mode
        :token
      end

      def self.project_filter?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            value: { type: 'string',
                     description: 'The option key stored on tickets, e.g. "waiting". Required.' },
            label: { type: 'string',
                     description: 'Display label for both languages. Defaults to the value.' },
            color: { type: 'string',
                     description: 'Hex colour like "#f59e0b". Omitted on create uses #000000.' },
            system_functions: {
              type: 'array',
              items: { type: 'string' },
              description: 'Status system functions from the registry, e.g. ["is_open"].'
            },
            apply_to_all_projects: {
              type: 'boolean',
              description: 'Run over every project the token reaches instead of one project_id.'
            }
          },
          required: %w[value]
        }
      end

      def self.execute(args:, context:)
        return forbidden unless admin_allowed?(context)

        args = symbolized(args)
        if args[:apply_to_all_projects].to_s == 'true'
          upsert_all(args, context)
        else
          project = resolve_project(args[:project_id], context)
          return project if project.is_a?(::Lalabase::Tools::Result)

          upsert_one(project, args, context)
        end
      end

      def self.upsert_one(project, args, context)
        ActsAsTenant.with_tenant(project.organisation) do
          authorize!(context, project, :update?)
          definition = status_definition(project)
          return ::Lalabase::Tools::Result.refused(StatusOptionSupport::NO_STATUS_FIELD, reason: :no_status_field) if definition.nil?

          actor = save(definition, args, context)
          result = actor.call
          return ::Lalabase::Tools::Result.refused(result.errors.join(', '), reason: result.code) unless result.success?

          json_result({
                        project_id: project.id, project_name: project.name,
                        definition: definition_payload(definition.reload),
                        option: actor.option, created: actor.created?
                      })
        end
      end
      private_class_method :upsert_one

      def self.upsert_all(args, context)
        projects = candidate_projects(context)
        results = projects.map do |project|
          ActsAsTenant.with_tenant(project.organisation) do
            permitted?(context, project) ? project_result(project, args, context) : forbidden_result(project)
          end
        end
        scoped_by_policy!(context)

        json_result({
                      results: results,
                      total: results.size,
                      succeeded: results.count { |row| row[:status] == 'ok' },
                      failed: results.count { |row| row[:status] != 'ok' }
                    })
      end
      private_class_method :upsert_all

      # The per-project row of apply_to_all_projects. It never raises for a
      # project: a missing status field or a refused write is an answer about
      # that project, not a failure of the run.
      def self.project_result(project, args, context)
        definition = status_definition(project)
        return refused_result(project, 'no_status_field', StatusOptionSupport::NO_STATUS_FIELD) if definition.nil?

        actor = save(definition, args, context)
        result = actor.call
        return refused_result(project, result.code, result.errors.join(', ')) unless result.success?

        { project_id: project.id, project_name: project.name, status: 'ok',
          definition: definition_payload(definition.reload),
          option: actor.option, created: actor.created? }
      end
      private_class_method :project_result

      def self.forbidden_result(project)
        { project_id: project.id, project_name: project.name, status: 'refused', code: 'forbidden',
          message: 'project update permission missing' }
      end
      private_class_method :forbidden_result

      def self.refused_result(project, code, message)
        { project_id: project.id, project_name: project.name, status: 'refused',
          code: code.to_s, message: message }
      end
      private_class_method :refused_result

      def self.save(definition, args, context)
        Zeitenplus::Actors::SaveTicketAttributeOption.new(
          attribute_definition: definition,
          value: args[:value],
          label: args[:label],
          color: args[:color],
          system_functions: args[:system_functions],
          position: args[:position],
          current_user: context.actor
        )
      end
      private_class_method :save
    end
  end
end
