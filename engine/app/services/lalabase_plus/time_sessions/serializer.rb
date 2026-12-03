# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The row the plus time surfaces answer: the core serializer's shape (one
    # vocabulary, never a second set of field names) plus the three fields S5 and
    # S7.2 add — the tag names and the wall-clock start/end of the sidecar span.
    #
    # `start_time`/`end_time` are "HH:MM" or null, as R1 §5 asks. An entry
    # without a span answers null for both fields, so a client can tell "no
    # start/end" from a span that happens to start at midnight.
    #
    # Read by GET /api/plus/v1/time_sessions (and its show/update answer), the
    # MCP+ list/update/create answers. Core's own surfaces keep their row.
    module Serializer
      module_function

      def row(session)
        span = session.plus_time_session_span
        # Taggable reads tag names through Tag, which is tenant-scoped. An
        # aggregate list runs without one tenant, so each row is read under its
        # own organisation; a preloaded list costs no query.
        tags = ActsAsTenant.with_tenant(session.organisation) { session.tag_list }
        ::TimeSessions::Serializer.row(session).merge(
          tags: tags.sort,
          start_time: clock(span&.start_time),
          end_time: clock(span&.end_time)
        )
      end

      def clock(value)
        value&.strftime('%H:%M')
      end
      private_class_method :clock
    end
  end
end
