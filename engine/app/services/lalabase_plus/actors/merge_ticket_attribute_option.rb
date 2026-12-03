# frozen_string_literal: true

module LalabasePlus
  module Actors
    # The engine's name for the core merge actor. Removing an option is
    # merge-only (R3): the core Actors::MergeTicketAttributeOption rewrites every
    # ticket carrying the source value and then drops the source option, inside
    # its own transaction, keeping the per-ticket audit chain.
    #
    # Nothing is reimplemented here on purpose: the REST endpoint and the MCP+
    # tool call this class, which calls the core actor's #perform unchanged.
    # `#updated_count` is available when callers use `.new(...).call`, as the web
    # controller does.
    class MergeTicketAttributeOption < ::Actors::MergeTicketAttributeOption
    end
  end
end
