# frozen_string_literal: true

module Zeitenplus
  module Tools
    # Renames one tag of an organisation (R4 §4), through the same core actor and
    # rule object as PATCH /api/plus/v1/organisations/:id/tags/:id.
    #
    # Admin: needs the R9 permission and TagPolicy#update? (account admins). A
    # name another tag already has is refused with name_taken, an unusable name
    # with name_invalid.
    class RenameTag < TagAdminTool
      def self.tool_name
        'rename_tag'
      end

      def self.foreign_text
        nil
      end

      def self.description
        'Renames a tag of an organisation. The name is normalised like the web form ' \
          '(trimmed, lowercased). Another tag already holding the name is refused ' \
          '(name_taken); a blank, comma-containing or too long name is refused ' \
          '(name_invalid). Returns the tag with its usage counts.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            organisation_id: { type: 'string', description: 'UUID of the organisation.' },
            tag_id: { type: 'string', description: 'UUID of the tag to rename.' },
            name: { type: 'string', description: 'The new name.' }
          },
          required: %w[organisation_id tag_id name]
        }
      end

      def self.execute(args:, context:)
        args, organisation = resolve(args: args, context: context)
        return organisation if organisation.is_a?(::Lalabase::Tools::Result)

        ActsAsTenant.with_tenant(organisation) do
          tag = self.tag(organisation, args[:tag_id])
          return tag if tag.is_a?(::Lalabase::Tools::Result)

          authorize!(context, tag, :update?)
          outcome = Zeitenplus::Tags::Admin.rename(tag: tag, name: args[:name], actor: context.actor)
          return failure(outcome) unless outcome.success?

          json_result({ data: Zeitenplus::Tags::Serializer.call(outcome.tag) })
        end
      end
    end
  end
end
