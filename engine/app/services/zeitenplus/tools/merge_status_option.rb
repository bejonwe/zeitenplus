# frozen_string_literal: true

module Zeitenplus
  module Tools
    # R3: merge one status option into another. Tickets carrying `from` are
    # rewritten to `into`, then the `from` option is removed — the only removal
    # path, so no ticket keeps a dangling status. The write is the core
    # Actors::MergeTicketAttributeOption, wrapped by the engine actor, so the
    # MCP+ tool and the REST endpoint cannot drift.
    #
    # Admin-only and mutating (R9); token-scoped so the project is resolved and
    # checked by the tool itself.
    class MergeStatusOption < Base
      extend StatusOptionSupport

      def self.tool_name
        'merge_status_option'
      end

      def self.foreign_text
        "the project's name and status option labels"
      end

      def self.description
        'Merges one status option into another in a project: every ticket with the `from` value ' \
          'is moved to `into`, then the `from` option is removed. Returns the number of tickets moved.'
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
            from: { type: 'string', description: 'The status value to remove, e.g. "waiting". Required.' },
            into: { type: 'string', description: 'The status value that replaces it, e.g. "in_progress". Required.' }
          },
          required: %w[from into]
        }
      end

      def self.execute(args:, context:)
        return forbidden unless admin_allowed?(context)

        args = symbolized(args)
        project = resolve_project(args[:project_id], context, message: 'project_id is required')
        return project if project.is_a?(::Lalabase::Tools::Result)

        ActsAsTenant.with_tenant(project.organisation) do
          authorize!(context, project, :update?)
          definition = status_definition(project)
          return ::Lalabase::Tools::Result.refused(StatusOptionSupport::NO_STATUS_FIELD, reason: :no_status_field) if definition.nil?

          merge(project, definition, args, context)
        end
      end

      def self.merge(project, definition, args, context)
        actor = Zeitenplus::Actors::MergeTicketAttributeOption.new(
          attribute_definition: definition,
          source_value: args[:from].to_s,
          target_value: args[:into].to_s,
          current_user: context.actor
        )
        result = actor.call
        return ::Lalabase::Tools::Result.refused(result.errors.join(', '), reason: result.code) unless result.success?

        json_result({
                      project_id: project.id,
                      project_name: project.name,
                      definition: definition_payload(definition.reload),
                      removed: args[:from].to_s,
                      into: args[:into].to_s,
                      updated_count: actor.updated_count
                    })
      end
      private_class_method :merge
    end
  end
end
