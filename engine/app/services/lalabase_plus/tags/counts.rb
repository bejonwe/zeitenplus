# frozen_string_literal: true

module LalabasePlus
  module Tags
    # The usage counts of one tag, in the vocabulary both surfaces answer with.
    #
    # Tag.with_usage_counts is the core's own single-query aggregate (it counts
    # tickets, notes, documents and the time entries that are not soft-deleted),
    # so this module only renames its columns: the API says time_entries, the
    # core column says time_sessions_count.
    module Counts
      KEYS = {
        tickets: :tickets_count,
        time_entries: :time_sessions_count,
        notes: :notes_count,
        documents: :documents_count
      }.freeze

      # @param tag [Tag] a tag, with or without the usage columns selected
      # @return [Hash{Symbol => Integer}]
      def self.for(tag)
        counted = tag.respond_to?(:tickets_count) ? tag : Tag.with_usage_counts.find(tag.id)
        KEYS.transform_values { |column| counted.public_send(column).to_i }
      end
    end
  end
end
