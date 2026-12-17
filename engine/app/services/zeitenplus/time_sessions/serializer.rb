# frozen_string_literal: true

module Zeitenplus
  module TimeSessions
    # The row the plus time surfaces answer: the core serializer's shape (one
    # vocabulary, never a second set of field names) plus the fields S5, S7.2
    # and the billing write add — the tag names, the wall-clock start/end of the
    # sidecar span, the invoice number and the Abrechnung the entry is in.
    #
    # `start_time`/`end_time` are "HH:MM" or null, as R1 §5 asks. An entry
    # without a span answers null for both fields, so a client can tell "no
    # start/end" from a span that happens to start at midnight.
    #
    # `invoice_number` is the entry's own column (set when its Abrechnung is
    # billed); `billing_id` is its time_session_group_id (null outside any
    # Abrechnung). Both are null for an entry in no Abrechnung.
    #
    # Read by GET /api/plus/v1/time_sessions (and its show/update answer), the
    # MCP+ list/update/create answers and the bill answer. Core's own surfaces
    # keep their row.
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
          end_time: clock(span&.end_time),
          invoice_number: session.invoice_number,
          billing_id: session.time_session_group_id
        )
      end

      def clock(value)
        value&.strftime('%H:%M')
      end
      private_class_method :clock
    end
  end
end
