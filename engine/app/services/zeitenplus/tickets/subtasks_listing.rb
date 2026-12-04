# frozen_string_literal: true

module Zeitenplus
  module Tickets
    # Shared query and payload builder for listing a ticket's direct sub-tasks
    # across REST+ (GET /api/plus/v1/tickets/:id/subtasks) and MCP+
    # (list_subtasks), so both surfaces return identical ordering, counts,
    # ancestry, and pagination.
    class SubtasksListing
      DEFAULT_PER_PAGE = 25
      MAX_PER_PAGE = 100

      Result = Struct.new(:ticket, :rows, :counts_cache, :ancestors, :progress, :page, :per_page, :total,
                          keyword_init: true)

      def self.call(ticket:, current_user:, token: nil, page: nil, per_page: nil)
        new(ticket: ticket, current_user: current_user, token: token, page: page, per_page: per_page).call
      end

      def self.payload(result, current_user:)
        ActsAsTenant.with_tenant(result.ticket.organisation) do
          serializer = ::Tickets::Serializer.new(current_user: current_user)
          serializer.preload_status_functions([result.ticket.project_id]) if result.rows.any?

          {
            data: result.rows.map do |child|
              serializer.summary(child).merge(subtasks: result.counts_cache.fetch(child))
            end,
            meta: {
              ticket: {
                id: result.ticket.id,
                number: result.ticket.number,
                title: result.ticket.title,
                parent_id: result.ticket.parent_id
              },
              ancestors: result.ancestors.map do |ancestor|
                { id: ancestor.id, number: ancestor.number, project_id: ancestor.project_id }
              end,
              progress: result.progress,
              page: result.page,
              per_page: result.per_page,
              total: result.total
            }
          }
        end
      end

      def initialize(ticket:, current_user:, token: nil, page: nil, per_page: nil)
        @ticket = ticket
        @current_user = current_user
        @token = token
        @page = ::ListPaging.page(page)
        @per_page = ::ListPaging.per_page(per_page, default: DEFAULT_PER_PAGE, max: MAX_PER_PAGE)
      end

      def call
        ActsAsTenant.with_tenant(@ticket.organisation) do
          base = ::Ticket.where(
            organisation_id: @ticket.organisation_id,
            project_id: @ticket.project_id,
            parent_id: @ticket.id
          )
          relation = ::Tickets::ReadableForToken.call(
            user: @current_user,
            organisation: @ticket.organisation,
            relation: base,
            token: @token
          )
          rows = relation.includes(:creator, :assignees)
                         .ordered_by_number
                         .limit(@per_page)
                         .offset((@page - 1) * @per_page)
                         .to_a

          counts_cache = ::Tickets::SubtaskCountsCache.new
          counts_cache.preload([@ticket, *rows])
          ancestors = ::Tickets::Ancestry.call(ticket: @ticket)

          Result.new(
            ticket: @ticket,
            rows: rows,
            counts_cache: counts_cache,
            ancestors: ancestors,
            progress: progress_for(counts_cache.fetch(@ticket)),
            page: @page,
            per_page: @per_page,
            total: relation.count
          )
        end
      end

      private

      def progress_for(counts)
        done = counts[:done]
        total = counts[:total]
        percent = total.positive? ? (done * 100 / total) : 0
        { done: done, total: total, percent: percent }
      end
    end
  end
end
