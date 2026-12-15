# frozen_string_literal: true

module Zeitenplus
  module Tools
    # MCP+ list_time_sessions — the rows of GET /api/plus/v1/time_sessions, by the
    # same reader (Zeitenplus::TimeSessions::Listing), so the two surfaces cannot
    # answer different sets for the same filters (R6 §1, §5).
    #
    # Token-scoped: the list spans every organisation and project the token reaches,
    # and the reach is part of the answer. It is record-mode because no project gate
    # authorized the call; the Listing's per-organisation ViewingScope IS the policy
    # decision, marked with scoped_by_policy!.
    class ListTimeSessions < Base
      def self.scope_mode
        :token
      end

      def self.requires_actor?
        true
      end

      def self.authorization_mode
        :record
      end

      def self.tool_name
        'list_time_sessions'
      end

      def self.foreign_text
        'time entry descriptions, tag names and the names of people'
      end

      def self.description
        'Lists booked time entries as JSON, newest first, across every organisation and ' \
          'project this token may see, narrowed by the same visibility rule as the web ' \
          'time list. Filters (all optional): from and to (YYYY-MM-DD, inclusive), ' \
          'project_id, ticket_id, tag (a tag name, or a tag UUID), creator ("me" for your ' \
          'own entries, "all" for everyone you may see; default all) and billed ' \
          '("true", "false" or "any"; default any). meta carries page, per_page, total ' \
          'and total_minutes over the whole filtered set, not only the page. Supports ' \
          'page and per_page (max 100).'
      end

      def self.input_schema
        {
          type: 'object',
          properties: {
            from: { type: 'string', description: 'First day to include, YYYY-MM-DD.' },
            to: { type: 'string', description: 'Last day to include, YYYY-MM-DD (inclusive).' },
            project_id: { type: 'string', description: 'UUID of a project: only its entries.' },
            ticket_id: { type: 'string', description: 'UUID of a ticket: only entries booked on it.' },
            tag: { type: 'string', description: 'Tag name (or tag UUID) on the entry or on its ticket.' },
            creator: { type: 'string', enum: %w[me all],
                       description: '"me" for your own entries, "all" for every entry you may see.' },
            billed: { type: 'string', enum: %w[true false any],
                      description: 'Billing state: true, false or any (default).' },
            page: { type: 'integer', description: 'Page number, 1-based.' },
            per_page: { type: 'integer',
                        description: "Items per page (max #{::Zeitenplus::TimeSessions::Listing::MAX_PER_PAGE})." }
          },
          required: []
        }
      end

      def self.execute(args:, context:)
        return ::Lalabase::Tools::Result.new(error: 'token context missing') unless token_wide?(context)

        args = symbolized(args)
        # The Listing decides what is visible per organisation; marking it keeps the
        # D7 tripwire armed without pretending a single policy scope covered the read.
        scoped_by_policy!(context)

        page = ::Zeitenplus::TimeSessions::Listing.call(
          user: context.actor, reach: context.reach,
          from: args[:from], to: args[:to], project_id: args[:project_id],
          ticket_id: args[:ticket_id], tag: args[:tag], creator: args[:creator],
          billed: args[:billed], page: args[:page], per_page: args[:per_page]
        )

        json_result(
          {
            data: page.rows.map { |session| ::Zeitenplus::TimeSessions::Serializer.row(session) },
            meta: { page: page.page, per_page: page.per_page, total: page.total,
                    total_minutes: page.total_minutes }
          }
        )
      rescue ::Zeitenplus::TimeSessions::Listing::InvalidArgument, ListPaging::InvalidArgument => e
        ::Lalabase::Tools::Result.invalid_input(e.message)
      end
    end
  end
end
