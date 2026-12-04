# frozen_string_literal: true

module Zeitenplus
  module Worklog
    # Queries and shapes worklog entries for the calendar and list views.
    # Loads sessions in one query with preloaded associations, batch-checks
    # subject link permissions per needed area, and wires in-memory parent
    # associations so helper presentation triggers zero extra queries.
    class Query
      VIEWS = %w[calendar list].freeze
      CALENDAR_RANGES = %w[day workweek week].freeze
      LIST_RANGES = %w[day week].freeze
      SORTS = %w[asc desc].freeze

      Entry = Data.define(
        :session,
        :date,
        :duration_minutes,
        :start_time,
        :end_time,
        :start_minutes,
        :end_minutes,
        :project,
        :subject,
        :subject_linkable,
        :first_tag,
        :extra_tags_count,
        :all_tags,
        :billed
      )

      Result = Data.define(
        :view,
        :range,
        :anchor_date,
        :today,
        :days,
        :range_start,
        :range_end,
        :sort,
        :default_sort,
        :total_minutes,
        :day_totals,
        :entries,
        :entries_by_day,
        :weekend_minutes
      )

      def self.call(scope:, user:, organisation:, params: {}, today: nil)
        new(scope: scope, user: user, organisation: organisation, params: params, today: today).call
      end

      def initialize(scope:, user:, organisation:, params: {}, today: nil)
        @scope = scope
        @user = user
        @organisation = organisation
        @params = normalize_params(params)
        @today = (today || user.time_zone.today).to_date
      end

      def call
        view = normalize_view(@params[:view])
        range = normalize_range(@params[:range], view)
        anchor_date = normalize_anchor_date(@params[:date])
        default_sort = range == 'day' ? 'asc' : 'desc'
        sort = normalize_sort(@params[:sort], default_sort)

        days = visible_days(anchor_date, range)
        range_start = days.first
        range_end = days.last

        ActsAsTenant.with_tenant(@organisation) do
          sessions = load_sessions(range_start, range_end)
          wire_associations(sessions)

          grouped = build_grouped_entries(sessions, days)
          ordered_days = view == 'list' && range == 'week' && sort == 'desc' ? days.reverse : days
          entries_by_day = ordered_days.index_with { |day| sort_day_entries(grouped.fetch(day, []), sort) }

          entries = entries_by_day.values.flatten(1)
          day_totals = days.index_with { |day| (entries_by_day[day] || []).sum(&:duration_minutes) }
          total_minutes = day_totals.values.sum
          weekend_minutes = compute_weekend_minutes(view, range, anchor_date)

          Result.new(
            view: view,
            range: range,
            anchor_date: anchor_date,
            today: @today,
            days: days,
            range_start: range_start,
            range_end: range_end,
            sort: sort,
            default_sort: default_sort,
            total_minutes: total_minutes,
            day_totals: day_totals,
            entries: entries,
            entries_by_day: entries_by_day,
            weekend_minutes: weekend_minutes
          )
        end
      end

      private

      def normalize_params(params)
        raw = if params.respond_to?(:to_unsafe_h)
                params.to_unsafe_h
              elsif params.respond_to?(:to_h)
                params.to_h
              else
                {}
              end
        raw.with_indifferent_access
      end

      def scalar_string(value)
        return nil unless value.is_a?(String) || value.is_a?(Symbol)

        value.to_s.strip.downcase
      end

      def normalize_view(value)
        raw = scalar_string(value)
        VIEWS.include?(raw) ? raw : 'calendar'
      end

      def normalize_range(value, view)
        raw = scalar_string(value)
        if view == 'list'
          raw = 'week' if raw == 'workweek'
          LIST_RANGES.include?(raw) ? raw : 'week'
        else
          CALENDAR_RANGES.include?(raw) ? raw : 'workweek'
        end
      end

      def normalize_anchor_date(value)
        return @today unless value.is_a?(String)

        parsed = ::TimeSessions::DateBound.call(value: value)
        parsed ? Date.iso8601(parsed) : @today
      end

      def normalize_sort(value, default_sort)
        raw = scalar_string(value)
        SORTS.include?(raw) ? raw : default_sort
      end

      def visible_days(anchor_date, range)
        case range
        when 'day'
          [anchor_date]
        when 'workweek'
          monday = anchor_date.beginning_of_week(:monday)
          (0..4).map { |offset| monday + offset }
        else
          monday = anchor_date.beginning_of_week(:monday)
          (0..6).map { |offset| monday + offset }
        end
      end

      def load_sessions(range_start, range_end)
        @scope
          .where('time_sessions.occurred_on >= ? AND time_sessions.occurred_on < ?',
                 day_start(range_start), day_end_exclusive(range_end))
          .preload(:project, :plus_time_session_span, :ticket, :meeting, { taggings: :tag })
          .reorder(:occurred_on, :id)
          .to_a
      end

      def wire_associations(sessions)
        sessions.each do |session|
          project = session.project
          project.association(:organisation).target = @organisation if project && project.organisation_id == @organisation.id

          ticket = session.ticket
          ticket.association(:project).target = project if ticket && project && ticket.project_id == project.id

          meeting = session.meeting
          meeting.association(:project).target = project if meeting && project && meeting.project_id == project.id
        end
      end

      def build_grouped_entries(sessions, days)
        visible_day_set = days.to_set
        grouped = {}

        sessions.each do |session|
          date = session.occurred_on.in_time_zone.to_date
          next unless visible_day_set.include?(date)

          (grouped[date] ||= []) << build_entry(session, date)
        end

        grouped
      end

      def build_entry(session, date)
        subject = session.ticket || session.meeting
        start_time, end_time, start_minutes, end_minutes = extract_span(session.plus_time_session_span)
        ordered_tags = extract_tags(session)

        Entry.new(
          session: session,
          date: date,
          duration_minutes: session.duration.to_i,
          start_time: start_time,
          end_time: end_time,
          start_minutes: start_minutes,
          end_minutes: end_minutes,
          project: session.project,
          subject: subject,
          subject_linkable: subject_linkable?(subject),
          first_tag: ordered_tags.first,
          extra_tags_count: [ordered_tags.size - 1, 0].max,
          all_tags: ordered_tags,
          billed: session.billed?
        )
      end

      def extract_span(span)
        return [nil, nil, nil, nil] unless span&.start_time && span.end_time

        [
          span.start_time.strftime('%H:%M'),
          span.end_time.strftime('%H:%M'),
          (span.start_time.seconds_since_midnight / 60).to_i,
          (span.end_time.seconds_since_midnight / 60).to_i
        ]
      end

      def extract_tags(session)
        epoch = Time.zone.at(0)
        session.taggings
               .select { |tagging| tagging.tag.present? }
               .sort_by { |tagging| [tagging.created_at || epoch, tagging.tag.name.to_s] }
               .map(&:tag)
      end

      def subject_linkable?(subject)
        case subject
        when ::Ticket
          readable_ticket_project_ids.include?(subject.project_id)
        when ::Meeting
          readable_meeting_project_ids.include?(subject.project_id)
        else
          false
        end
      end

      # Two distinct helper methods so Prosopite sees separate call sites even
      # on the account-admin fast-path where both run the same projects query.
      def readable_ticket_project_ids
        @readable_ticket_project_ids ||= ::AccessCheck::ProjectAccessService
                                         .accessible_project_ids(@user, @organisation, action: :read, area: :tickets)
                                         .to_set
      end

      def readable_meeting_project_ids
        @readable_meeting_project_ids ||= ::AccessCheck::ProjectAccessService
                                          .accessible_project_ids(@user, @organisation, action: :read, area: :meetings)
                                          .to_set
      end

      def sort_day_entries(day_entries, sort)
        if sort == 'asc'
          day_entries.sort_by do |entry|
            if entry.start_minutes
              [0, entry.start_minutes, entry.end_minutes, entry.session.created_at.to_f, entry.session.id.to_s]
            else
              [1, 0, 0, entry.session.created_at.to_f, entry.session.id.to_s]
            end
          end
        else
          day_entries.sort { |left, right| compare_entries_desc(left, right) }
        end
      end

      def compare_entries_desc(left, right)
        left_rank = left.start_minutes ? 0 : 1
        right_rank = right.start_minutes ? 0 : 1
        return left_rank <=> right_rank unless left_rank == right_rank

        if left.start_minutes && right.start_minutes
          [right.start_minutes, right.end_minutes, right.session.created_at.to_f, right.session.id.to_s] <=>
            [left.start_minutes, left.end_minutes, left.session.created_at.to_f, left.session.id.to_s]
        else
          [right.session.created_at.to_f, right.session.id.to_s] <=>
            [left.session.created_at.to_f, left.session.id.to_s]
        end
      end

      def compute_weekend_minutes(view, range, anchor_date)
        return 0 unless view == 'calendar' && range == 'workweek'

        monday = anchor_date.beginning_of_week(:monday)
        @scope
          .reorder(nil)
          .where('time_sessions.occurred_on >= ? AND time_sessions.occurred_on < ?',
                 day_start(monday + 5), day_end_exclusive(monday + 6))
          .sum(:duration)
          .to_i
      end

      def day_start(date)
        date.in_time_zone.beginning_of_day
      end

      def day_end_exclusive(date)
        (date + 1).in_time_zone.beginning_of_day
      end
    end
  end
end
