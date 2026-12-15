# frozen_string_literal: true

module Zeitenplus
  module Tools
    # The tag directory on MCP+: the same rows as
    # GET /api/plus/v1/organisations/:id/tags, read through the same listing and
    # serializer.
    #
    # A read, so a read-only token sees it. Token-scoped and record-mode: the
    # token's reach decides the organisation, TagPolicy::Scope and the token's
    # project links decide the rows, and scoped_by_policy! marks that decision
    # for the MCP tripwire.
    class ListTags < Base
      def self.scope_mode
        :token
      end

      def self.requires_actor?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.tool_name
        'list_tags'
      end

      def self.foreign_text
        'tag names'
      end

      def self.description
        'Lists the tags of one organisation as JSON, by name. Each row carries id, name, ' \
          'usage counts per type (tickets, time_entries, notes, documents) and uses_count. ' \
          'organisation_id must be one the token reaches (list_organisations names them).'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            organisation_id: { type: 'string',
                               description: 'UUID of the organisation whose tags to list.' }
          },
          required: ['organisation_id']
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        organisation = TagAccess.organisation(context, args[:organisation_id])
        return organisation if organisation.is_a?(::Lalabase::Tools::Result)

        ActsAsTenant.with_tenant(organisation) do
          relation = Pundit.policy_scope!(context.actor, Tag)
          scoped_by_policy!(context)
          rows = Zeitenplus::Tags::Listing.new(
            relation: relation, token: context.token, organisation: organisation
          ).rows

          json_result({ data: rows.map { |tag| Zeitenplus::Tags::Serializer.call(tag) } })
        end
      end
    end
  end
end
