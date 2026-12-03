# frozen_string_literal: true

module LalabasePlus
  module Tags
    # The tag directory, bounded by the token's reach.
    #
    # The relation handed in is already Pundit-scoped (TagPolicy::Scope): account
    # admins see every tag of the organisation, everyone else only the tags used
    # in a project they may read. A token that is linked to selected projects
    # narrows further, because a tag used only in a project outside the token's
    # reach must not appear through it.
    #
    # The counts come from Tag.with_usage_counts, the core's single lateral
    # aggregate, so the list is one query for all rows (plus one for the token
    # filter). Deleted time entries are counted nowhere, exactly as in the web
    # tag list.
    class Listing
      def initialize(relation:, token:, organisation:)
        @relation = relation
        @token = token
        @organisation = organisation
      end

      # @return [Array<Tag>] rows with the usage columns selected, by name
      def rows
        narrowed.with_usage_counts.order(:name).to_a
      end

      private

      attr_reader :relation, :token, :organisation

      def narrowed
        project_ids = token&.reach&.project_ids_for(organisation.id)
        return relation if project_ids.nil?

        relation.where(id: tag_ids_used_in(project_ids))
      end

      # The tag ids that hang on something in one of the token's projects. Time
      # entries carry their project directly, the other three records too; all
      # four are Taggable, so one OR over taggings is enough.
      def tag_ids_used_in(project_ids)
        return Tag.none if project_ids.empty?

        Tagging
          .where(taggable_type: 'Ticket', taggable_id: Ticket.where(project_id: project_ids).select(:id))
          .or(Tagging.where(taggable_type: 'Note', taggable_id: Note.where(project_id: project_ids).select(:id)))
          .or(Tagging.where(taggable_type: 'Document',
                            taggable_id: Document.where(project_id: project_ids).select(:id)))
          .or(Tagging.where(taggable_type: 'TimeSession',
                            taggable_id: TimeSession.where(project_id: project_ids).select(:id)))
          .select(:tag_id)
      end
    end
  end
end
