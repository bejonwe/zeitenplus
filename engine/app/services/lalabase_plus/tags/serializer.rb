# frozen_string_literal: true

module LalabasePlus
  module Tags
    # The one row shape of the tag directory: REST and MCP+ answer with it.
    #
    # The usage counts are the core's (Tag.with_usage_counts); a row that already
    # carries the selected columns uses them, a plain Tag is loaded once with
    # them. `uses_count` is their sum, as in the web tag list.
    module Serializer
      def self.call(tag)
        counted = tag.respond_to?(:tickets_count) ? tag : Tag.with_usage_counts.find(tag.id)
        {
          id: counted.id,
          name: counted.name,
          usage: Counts.for(counted),
          uses_count: counted.uses_count.to_i
        }
      end
    end
  end
end
