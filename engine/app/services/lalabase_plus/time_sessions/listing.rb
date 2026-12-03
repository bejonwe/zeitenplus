# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The filterable time-entry list of REST and MCP+ (R6 §1).
    #
    # One reader for both surfaces: GET /api/plus/v1/time_sessions and the MCP+
    # tool list_time_sessions pass the same filters here, so the two cannot drift.
    #
    # What a caller may see is decided by the core, not copied:
    #   * the token's reach (PersonalAccessToken::Reach) bounds organisations and
    #     projects exactly as every other token-wide reader does;
    #   * TimeSessions::ViewingScope.for_organisation applies the web's all / own
    #     / none rule to each organisation, the same object TimeSessionPolicy::Scope
    #     uses. A project the person was removed from, or one where they may not
    #     see their own time, contributes no rows.
    #
    # Filters are applied after that narrowing, so none of them can widen it.
    # from/to are calendar days in the application zone, inclusive, parsed the
    # way the web list parses its bounds (TimeSessionFilterService#parse_bound).
    # tag matches a tag on the booking OR on its ticket, as the web tag filter
    # does. An unknown filter value is refused (InvalidArgument) instead of being
    # ignored: a list that silently drops a filter answers the wrong question.
    class Listing
      DEFAULT_PER_PAGE = 25
      MAX_PER_PAGE = 100
      CREATORS = %w[me all].freeze
      BILLED = %w[true false any].freeze

      class InvalidArgument < ArgumentError; end

      # rows: the requested page, creators preloaded for the serializer.
      # total / total_minutes: over every row the page is cut from.
      Page = Struct.new(:rows, :page, :per_page, :total, :total_minutes, keyword_init: true)

      def self.call(user:, reach:, **filters)
        new(user: user, reach: reach, **filters).call
      end

      def initialize(user:, reach:, from: nil, to: nil, project_id: nil, ticket_id: nil, tag: nil,
                     creator: nil, billed: nil, page: nil, per_page: nil)
        @user = user
        @reach = reach
        @from = date_bound(:from, from)
        @to = date_bound(:to, to)
        @project_id = uuid_filter(:project_id, project_id)
        @ticket_id = uuid_filter(:ticket_id, ticket_id)
        @tag = tag_filter(tag)
        @creator = creator_filter(creator)
        @billed = billed_filter(billed)
        @page = ListPaging.page(page)
        @per_page = ListPaging.per_page(per_page, default: DEFAULT_PER_PAGE, max: MAX_PER_PAGE)
      end

      def call
        # Every organisation in reach is named explicitly (organisation_id), so the
        # query is built and run without an ambient tenant; an ambient one would
        # hide the other organisations of a multi-organisation token.
        ActsAsTenant.without_tenant do
          relation = filtered(visible_relation)
          rows = relation.includes(:creator, :tags, :plus_time_session_span)
                         .order(occurred_on: :desc, id: :desc)
                         .limit(@per_page).offset((@page - 1) * @per_page).to_a

          Page.new(rows: rows, page: @page, per_page: @per_page,
                   total: relation.count, total_minutes: relation.sum(:duration))
        end
      end

      private

      # One organisation's visible share, then the union of every organisation in
      # reach. The OR keeps the paging, the count and the sum over ONE relation,
      # so meta.total_minutes is the total of exactly the rows the page comes from.
      def visible_relation
        branches = organisations.map { |organisation| visible_in(organisation) }
        branches.reduce { |combined, branch| combined.or(branch) } || ::TimeSession.none
      end

      def organisations
        @organisations ||= ::Organisation.where(id: @reach.organisation_ids).to_a
      end

      # Core's all / own / none rule, and the token's project reach of that
      # organisation. Both narrow; neither widens.
      def visible_in(organisation)
        viewing = ::TimeSessions::ViewingScope.for_organisation(user: @user, organisation: organisation)
        relation = ::TimeSession.where(organisation_id: organisation.id)
        project_ids = @reach.project_ids_for(organisation.id)
        relation = relation.where(project_id: project_ids) unless project_ids.nil?
        viewing.apply(relation)
      end

      def filtered(relation)
        relation = by_date(relation)
        relation = relation.where(project_id: @project_id) if @project_id
        relation = relation.where(ticket_id: @ticket_id) if @ticket_id
        relation = by_tag(relation) if @tag
        relation = relation.where(creator_id: @user.id) if @creator == 'me'
        by_billed(relation)
      end

      # Exactly the web list's bound: a calendar day in the application zone,
      # inclusive at both ends.
      def by_date(relation)
        relation = relation.where('time_sessions.occurred_on >= ?', @from) if @from
        relation = relation.where('time_sessions.occurred_on <= ?', @to) if @to
        relation
      end

      def by_billed(relation)
        case @billed
        when 'true' then relation.billed
        when 'false' then relation.unbilled
        else relation
        end
      end

      # A booking matches when the tag is on the booking OR on its ticket, the
      # rule of TimeSessionFilterService#apply_tag_filter. Two IN subqueries, so a
      # booking tagged on both sides is still one row.
      def by_tag(relation)
        tag_ids = matching_tag_ids
        taggings = ::Tagging.where(tag_id: tag_ids)
        on_booking = taggings.where(taggable_type: ::TimeSession.name).select(:taggable_id)
        on_ticket = taggings.where(taggable_type: ::Ticket.name).select(:taggable_id)
        table = ::TimeSession.arel_table

        relation.where(table[:id].in(on_booking.arel).or(table[:ticket_id].in(on_ticket.arel)))
      end

      # Tags have no tenant scope of their own, but they do have an organisation:
      # an id or name outside the token's reach finds nothing.
      def matching_tag_ids
        value = @tag.to_s
        ActsAsTenant.without_tenant do
          tags = ::Tag.where(organisation_id: @reach.organisation_ids)
          tags = if ::Lalabase::Uuid.valid?(value)
                   tags.where(id: value)
                 else
                   tags.where(name: ::Tag.normalize_name(value))
                 end
          tags.select(:id)
        end
      end

      def date_bound(name, value)
        raw = value.to_s.strip
        return nil if raw.empty?

        canonical = ::TimeSessions::DateBound.call(value: raw)
        raise InvalidArgument, invalid_message(name) if canonical.nil?

        Time.zone.parse(canonical).public_send(name == :from ? :beginning_of_day : :end_of_day)
      end

      def uuid_filter(name, value)
        raw = value.to_s.strip
        return nil if raw.empty?
        raise InvalidArgument, invalid_message(name) unless ::Lalabase::Uuid.valid?(raw)

        raw
      end

      def tag_filter(value)
        return nil if value.nil?
        raise InvalidArgument, invalid_message(:tag) unless value.is_a?(String)

        value.strip.presence
      end

      def creator_filter(value)
        raw = value.to_s.strip.downcase
        return 'all' if raw.empty?
        raise InvalidArgument, invalid_message(:creator) unless CREATORS.include?(raw)

        raw
      end

      def billed_filter(value)
        raw = value.to_s.strip.downcase
        return 'any' if raw.empty?
        raise InvalidArgument, invalid_message(:billed) unless BILLED.include?(raw)

        raw
      end

      def invalid_message(name)
        I18n.t("lalabase_plus.time_sessions.listing.invalid_#{name}")
      end
    end
  end
end
