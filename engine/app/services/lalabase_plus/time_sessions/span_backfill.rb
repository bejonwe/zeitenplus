# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # S7.3: fills `plus_time_session_spans` from the start/end that older entries
    # still carry in their description (`14:00–15:30 · Design review`).
    #
    # The task is deliberately conservative (R1 §6):
    #
    # * only a leading prefix is read; the description is never written;
    # * a span is created only when the parsed range equals the stored duration,
    #   so a wrong or edited prefix can never invent a start/end;
    # * an entry that already has a span is left alone, which makes a second
    #   `apply` run a no-op;
    # * nothing is written unless `apply` is true.
    #
    # It reads `TimeSession.unscoped`, so soft-deleted entries are backfilled too
    # and a later restore keeps its span (S7.1). The organisation filter is a
    # plain `organisation_id` condition, never the request tenant.
    class SpanBackfill
      # `HH:MM–HH:MM · ` (en dash, hyphen also accepted), anchored at the start
      # of the description and tolerating leading whitespace.
      PREFIX = /\A\s*(\d{1,2}):(\d{2})\s*[–-]\s*(\d{1,2}):(\d{2})\s*·\s*/

      Result = Struct.new(:scanned, :matched, :mismatched, :unparsed, :already_has_span, :created, :applied,
                          keyword_init: true)

      class InvalidOrganisationId < ArgumentError; end
      class OrganisationNotFound < ArgumentError; end

      def initialize(organisation_id: nil, apply: false)
        @organisation_id = normalise_organisation_id(organisation_id)
        @apply = apply ? true : false
      end

      def call
        result = Result.new(scanned: 0, matched: 0, mismatched: 0, unparsed: 0,
                            already_has_span: 0, created: 0, applied: @apply)

        sessions.find_each do |time_session|
          result.scanned += 1
          classify(time_session, result)
        end

        result
      end

      private

      def sessions
        scope = ::TimeSession.unscoped.includes(:plus_time_session_span)
        scope = scope.where(organisation_id: @organisation_id) if @organisation_id
        scope
      end

      def classify(time_session, result)
        if span_exists?(time_session)
          result.already_has_span += 1
        elsif (range = parse_prefix(time_session.description))
          if span_minutes(range) == time_session.duration.to_i
            result.matched += 1
            result.created += 1 if write_span(time_session, range)
          else
            result.mismatched += 1
          end
        else
          result.unparsed += 1
        end
      end

      # [[hour, minute], [hour, minute]] or nil when the description has no
      # usable prefix. An impossible clock value (`25:00`) counts as unparsed.
      def parse_prefix(description)
        match = PREFIX.match(description.to_s)
        return nil if match.nil?

        range = match.captures.map(&:to_i).each_slice(2).to_a
        return nil unless range.all? { |hour, minute| hour.between?(0, 23) && minute.between?(0, 59) }

        range
      end

      # Can be zero or negative; such a range never equals a positive duration,
      # so it is counted as mismatched rather than created.
      def span_minutes(range)
        (range[1][0] * 60 + range[1][1]) - (range[0][0] * 60 + range[0][1])
      end

      def write_span(time_session, range)
        return false unless @apply

        ::LalabasePlus::TimeSessionSpan.create!(
          time_session: time_session,
          start_time: clock(range[0]),
          end_time: clock(range[1])
        )
        true
      end

      def clock((hour, minute))
        Time.zone.local(2000, 1, 1, hour, minute)
      end

      def span_exists?(time_session)
        time_session.plus_time_session_span.present?
      end

      def normalise_organisation_id(value)
        raw = value.to_s.strip
        return nil if raw.empty?

        raise InvalidOrganisationId, "invalid organisation_id #{value.inspect} (expected a UUID)" unless ::Lalabase::Uuid.valid?(raw)

        id = ::Lalabase::Uuid.dashed(raw)
        raise OrganisationNotFound, "no organisation with id #{id}" unless ::Organisation.where(id: id).exists?

        id
      end
    end
  end
end
