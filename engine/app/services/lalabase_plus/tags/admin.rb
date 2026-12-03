# frozen_string_literal: true

module LalabasePlus
  module Tags
    # The three organisation admin writes on a tag, shared by the REST
    # controller and the MCP+ tools (one rule object, two surfaces).
    #
    # Rename and merge are the core actors; this object only maps their outcome
    # into one shape and adds the counts the API promises. Delete goes through
    # LalabasePlus::Actors::DestroyTag, the engine actor that removes the
    # taggings and records an activity (the web controller still calls
    # Tag#destroy! directly; switching it is out of a fork step's scope).
    #
    # Refusals carry the core actor's code where it is meaningful (:name_taken,
    # :same_tag, :other_organisation, :not_found, :concurrent_change) and
    # :name_invalid for the three name problems of Tag.name_problem.
    class Admin
      RENAME_INVALID_CODES = %i[blank separator too_long validation_failed].freeze

      Outcome = Struct.new(:success, :code, :message, :tag, :counts, :duplicates, keyword_init: true) do
        def success?
          success
        end
      end

      def self.rename(tag:, name:, actor:)
        result = ::Actors::RenameTag.call(tag: tag, name: name, current_user: actor)
        return failure(result, invalid_code: :name_invalid) unless result.success?

        Outcome.new(success: true, tag: result.resource, counts: Counts.for(result.resource))
      end

      def self.merge(source:, target:, actor:)
        counts = Counts.for(source)
        duplicates = duplicate_taggings(source, target)
        result = ::Actors::MergeTags.call(source: source, target: target, current_user: actor)
        return failure(result) unless result.success?

        Outcome.new(success: true, tag: result.resource, counts: counts, duplicates: duplicates)
      end

      def self.destroy(tag:, actor:)
        actor_object = LalabasePlus::Actors::DestroyTag.new(tag: tag, current_user: actor)
        result = actor_object.call
        return failure(result) unless result.success?

        Outcome.new(success: true, tag: tag, counts: actor_object.counts)
      end

      def self.failure(result, invalid_code: nil)
        code = result.code
        code = invalid_code if invalid_code && RENAME_INVALID_CODES.include?(code)
        Outcome.new(success: false, code: code, message: Array(result.errors).to_sentence)
      end
      private_class_method :failure

      # A source tagging whose taggable already carries the target disappears
      # rather than becoming a second copy of the same pair.
      def self.duplicate_taggings(source, target)
        source_pairs = Tagging.where(tag_id: source.id).pluck(:taggable_type, :taggable_id)
        target_pairs = Tagging.where(tag_id: target.id).pluck(:taggable_type, :taggable_id)
        (source_pairs & target_pairs).size
      end
      private_class_method :duplicate_taggings
    end
  end
end
