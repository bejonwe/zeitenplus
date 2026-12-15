# frozen_string_literal: true

module Zeitenplus
  module Tools
    # Merges one tag into another (R4 §4), through the same core actor and rule
    # object as POST /api/plus/v1/organisations/:id/tags/:id/merge.
    #
    # Admin: needs the R9 permission and TagPolicy#merge? (account admins). The
    # target must be a tag of the same organisation; an entry carrying both tags
    # keeps one tagging, never two.
    class MergeTags < TagAdminTool
      def self.tool_name
        'merge_tags'
      end

      def self.foreign_text
        'tag names'
      end

      def self.description
        'Merges a tag into another tag of the same organisation: every entry is retagged ' \
          'with the target (an entry carrying both keeps one), saved filters naming the ' \
          'source are rewritten, and the source is deleted. Returns the target with its ' \
          'usage counts, how many taggings moved and how many were duplicates already.'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            organisation_id: { type: 'string', description: 'UUID of the organisation.' },
            tag_id: { type: 'string', description: 'UUID of the tag to merge away (the source).' },
            into: { type: 'string', description: 'UUID of the tag to merge into (the target).' }
          },
          required: %w[organisation_id tag_id into]
        }
      end

      def self.execute(args:, context:)
        args, organisation = resolve(args: args, context: context)
        return organisation if organisation.is_a?(::Lalabase::Tools::Result)

        ActsAsTenant.with_tenant(organisation) do
          source = tag(organisation, args[:tag_id])
          return source if source.is_a?(::Lalabase::Tools::Result)

          target = tag(organisation, args[:into])
          return target if target.is_a?(::Lalabase::Tools::Result)

          authorize!(context, source, :merge?)
          source_payload = { id: source.id, name: source.name }
          outcome = Zeitenplus::Tags::Admin.merge(source: source, target: target, actor: context.actor)
          return failure(outcome) unless outcome.success?

          json_result({
                        data: {
                          source: source_payload,
                          target: Zeitenplus::Tags::Serializer.call(outcome.tag),
                          affected: outcome.counts,
                          duplicates: outcome.duplicates
                        }
                      })
        end
      end
    end
  end
end
