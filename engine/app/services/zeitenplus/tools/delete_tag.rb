# frozen_string_literal: true

module Zeitenplus
  module Tools
    # Deletes one tag organisation-wide (R4 §5), through the engine actor
    # Zeitenplus::Actors::DestroyTag — the one that removes every tagging and
    # records an activity.
    #
    # Admin: needs the R9 permission and TagPolicy#destroy? (account admins). A
    # call without confirm: true is refused and deletes nothing.
    class DeleteTag < TagAdminTool
      def self.tool_name
        'delete_tag'
      end

      def self.foreign_text
        "the tag's name"
      end

      def self.description
        'Deletes a tag from the whole organisation: its taggings on tickets, time entries, ' \
          'notes and documents are removed and the tag is gone. Needs confirm: true; a call ' \
          'without it changes nothing. Returns the tag name and how many entries of each ' \
          'kind lost it.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            organisation_id: { type: 'string', description: 'UUID of the organisation.' },
            tag_id: { type: 'string', description: 'UUID of the tag to delete.' },
            confirm: { type: 'boolean',
                       description: 'Must be true: deleting a tag removes it from every entry.' }
          },
          required: %w[organisation_id tag_id confirm]
        }
      end

      def self.execute(args:, context:)
        args, organisation = resolve(args: args, context: context)
        return organisation if organisation.is_a?(::Lalabase::Tools::Result)

        ActsAsTenant.with_tenant(organisation) do
          tag = self.tag(organisation, args[:tag_id])
          return tag if tag.is_a?(::Lalabase::Tools::Result)

          authorize!(context, tag, :destroy?)
          unless args[:confirm] == true
            return ::Lalabase::Tools::Result.refused(
              'confirmation_required: deleting a tag needs confirm: true.',
              reason: :confirmation_required
            )
          end

          tag_id = tag.id
          name = tag.name
          outcome = Zeitenplus::Tags::Admin.destroy(tag: tag, actor: context.actor)
          return failure(outcome) unless outcome.success?

          json_result({ data: { id: tag_id, name: name, deleted: true, affected: outcome.counts } })
        end
      end
    end
  end
end
