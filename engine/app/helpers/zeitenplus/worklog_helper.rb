# frozen_string_literal: true

require 'zlib'

module Zeitenplus
  module WorklogHelper
    def worklog_subnav_tabs(organisation)
      tabs = [
        { key: :times, label: t('navigation.times_tabs.times'), path: organisation_time_sessions_path(organisation) },
        { key: :worklog, label: t('zeitenplus.worklog.nav_label'), path: zeitenplus_organisation_worklog_path(organisation) }
      ]
      if policy(::TimeSessionGroup).index?
        tabs << {
          key: :billings,
          label: t('navigation.times_tabs.billings'),
          path: organisation_time_session_groups_path(organisation)
        }
      end
      tabs
    end

    def worklog_format_duration(minutes)
      ::TimeSession.format_duration(minutes.to_i)
    end

    def worklog_format_signed_delta(delta_minutes)
      value = delta_minutes.to_i
      return "+#{worklog_format_duration(value)}" if value.positive?
      return "-#{worklog_format_duration(value.abs)}" if value.negative?

      '00:00'
    end

    def worklog_format_percent(delta_percent)
      return nil if delta_percent.nil?
      return "+#{delta_percent}%" if delta_percent.positive?
      return "#{delta_percent}%" if delta_percent.negative?

      '0%'
    end

    def worklog_period_heading(result)
      return l(result.anchor_date, format: :zeitenplus_day_heading) if result.range.to_s == 'day'

      start_format = result.range_start.year == result.range_end.year ? :zeitenplus_range_start : :zeitenplus_range_bound
      week_label = t('zeitenplus.worklog.toolbar.calendar_week', week: result.range_start.cweek)
      "#{l(result.range_start, format: start_format)} \u2013 #{l(result.range_end, format: :zeitenplus_range_bound)} (#{week_label})"
    end

    def worklog_nav_date(result, direction)
      step = result.range.to_s == 'day' ? 1 : 7
      case direction.to_sym
      when :prev then result.anchor_date - step
      when :next then result.anchor_date + step
      else raise ArgumentError, "unknown direction: #{direction.inspect}"
      end
    end

    def worklog_path_for(organisation, result, **overrides)
      target_view = overrides.fetch(:view, result.view).to_s
      target_range = overrides.fetch(:range, result.range).to_s
      target_range = 'week' if target_view == 'list' && target_range == 'workweek'
      target_date = overrides.fetch(:date, result.anchor_date)

      target_sort = if overrides.key?(:sort)
                      overrides[:sort]
                    elsif target_view == 'list' && result.view == 'list' && target_range == result.range
                      result.sort if result.sort != result.default_sort
                    end

      query = {
        view: target_view,
        range: target_range,
        date: target_date&.to_s,
        sort: target_sort.presence
      }.compact

      zeitenplus_organisation_worklog_path(organisation, query)
    end

    def worklog_project_tone(project)
      Zlib.crc32(project&.id.to_s) % 8
    end

    def worklog_subject_presentation(entry)
      entry.subject ? time_session_subject_presentation(entry.subject) : nil
    end

    def worklog_entry_editable?(entry)
      !entry.billed
    end

    def worklog_time_span_label(entry)
      return nil unless entry.start_time && entry.end_time

      "#{entry.start_time}\u2013#{entry.end_time}"
    end

    def worklog_hour_label(hour)
      format('%<hour>02d:00', hour: hour % 24)
    end

    def worklog_kpi_delta_minutes(card)
      return card.delta_minutes.to_i if card.respond_to?(:delta_minutes)

      card.current_minutes.to_i - card.previous_minutes.to_i
    end

    def worklog_kpi_direction(delta_minutes)
      return 'up' if delta_minutes.positive?
      return 'down' if delta_minutes.negative?

      'flat'
    end

    def worklog_opposite_sort(sort)
      sort.to_s == 'asc' ? 'desc' : 'asc'
    end

    def worklog_column_blocks(column)
      return column.blocks if column.respond_to?(:blocks)
      return column.placed_blocks if column.respond_to?(:placed_blocks)

      []
    end

    def worklog_column_unscheduled(column, worklog = nil)
      return column.unscheduled_entries if column.respond_to?(:unscheduled_entries)
      return column.unscheduled if column.respond_to?(:unscheduled)
      return [] unless worklog

      worklog.entries_by_day.fetch(column.date, []).select { |entry| entry.start_time.nil? || entry.end_time.nil? }
    end

    def worklog_block_overlapping?(block)
      return block.overlapping if block.respond_to?(:overlapping)
      return block.overlapping? if block.respond_to?(:overlapping?)
      return block.overlap_count.to_i > 1 if block.respond_to?(:overlap_count)

      block.width_pct.to_f < 100.0
    end

    def worklog_subject_tag(entry, empty_label: nil)
      presentation = worklog_subject_presentation(entry)
      unless presentation
        return empty_label ? tag.span(empty_label, class: 'zp-wl-subject-empty') : nil
      end

      content = safe_join(
        [
          tag.i(class: "bi #{presentation.icon}", aria: { hidden: true }),
          (tag.span(presentation.reference, class: 'zp-wl-subject-ref') if presentation.reference.present?),
          tag.span(presentation.title, class: 'zp-wl-subject-title')
        ].compact,
        ' '
      )

      if entry.subject_linkable
        link_to(content, presentation.path, class: 'zp-wl-subject-link', title: presentation.label, data: { turbo_frame: '_top' })
      else
        tag.span(content, class: 'zp-wl-subject-text', title: presentation.label)
      end
    end

    def worklog_tag_chip(tag_record)
      tag.span(class: 'zp-wl-tag-chip') do
        safe_join(
          [
            tag.i(class: 'bi bi-tag', aria: { hidden: true }),
            tag_record.name
          ],
          ' '
        )
      end
    end

    def worklog_first_tag_badge(entry)
      return nil unless entry.first_tag

      parts = [worklog_tag_chip(entry.first_tag)]
      if entry.extra_tags_count.positive?
        parts << tag.span(
          t('zeitenplus.worklog.entry.extra_tags', count: entry.extra_tags_count),
          class: 'zp-wl-tag-more'
        )
      end
      safe_join(parts, ' ')
    end
  end
end
