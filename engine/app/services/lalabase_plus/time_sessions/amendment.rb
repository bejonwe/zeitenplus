# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # One edit of one booking, shared by PATCH /api/plus/v1/time_sessions/:id and
    # the MCP+ tool update_time_session.
    #
    # The parsing rules stay the shared ones: duration, occurred_on, start/end
    # and tags go through LalabasePlus::TimeSessions::Booking (which itself calls
    # the core TimeSessions::Booking), and the write goes through
    # Actors::SaveTimeSession (its billed guards and transaction included). This
    # object adds only what an EDIT needs:
    #
    #   * partial input — absent attributes keep their current value, and the
    #     date/duration are only re-normalised when they were supplied, so an
    #     unrelated description edit can never shift a stored day;
    #   * a start/end edit uses the stored span for the half that was not sent,
    #     and an entry without a span derives the missing end from its stored
    #     duration (start only);
    #   * a ticket may be re-assigned inside the same project; a ticket of
    #     another project is refused with use_move_or_rebook (the entry cannot
    #     change project through this endpoint);
    #   * a billed entry is refused before anything is written, which also keeps
    #     its start/end unchanged (R1 §7).
    #
    # Rights are the caller's: the REST controller and the MCP tool authorize the
    # record through TimeSessionPolicy (:update?) before calling in.
    class Amendment
      Outcome = Booking::Outcome

      # Attributes this endpoint accepts. Project moves go through the move flow;
      # billed/creator/organisation are never caller-controlled.
      FIELDS = %i[occurred_on duration_minutes duration duration_string description customer_description
                  ticket_id start_time end_time tags].freeze

      EDIT_REFUSALS = %i[billed use_move_or_rebook ticket_not_found].freeze

      def self.call(session:, actor:, attributes:)
        new(session: session, actor: actor, attributes: attributes).call
      end

      # The text of a refusal, in the one vocabulary both surfaces answer with.
      # Booking refusals keep the core wording (they are the same rules); the
      # edit-only and span refusals live in the engine's locale files.
      def self.refusal_text(refusal)
        if ::TimeSessions::Booking::REFUSALS.include?(refusal)
          I18n.t("services.time_session_booking.#{refusal}")
        elsif Booking::REFUSALS.include?(refusal) || EDIT_REFUSALS.include?(refusal)
          I18n.t("lalabase_plus.time_sessions.#{refusal}")
        else
          refusal.to_s
        end
      end

      def initialize(session:, actor:, attributes:)
        @session = session
        @actor = actor
        @attributes = attributes.to_h.symbolize_keys.slice(*FIELDS)
        # `duration` is the MCP/plan spelling of the core `duration_string`.
        return unless @attributes.key?(:duration) && !@attributes.key?(:duration_string)

        @attributes[:duration_string] = @attributes.delete(:duration)
      end

      def call
        return failure(:billed) if @session.billed?

        ticket = ticket_change
        return ticket if ticket.is_a?(Outcome)

        booking = booking_for
        return failure(booking.refusal, booking.message) if booking.refused?

        booking.save(@session, attributes: attributes_from(booking, ticket))
      end

      private

      def times_given?
        @attributes.key?(:start_time) || @attributes.key?(:end_time)
      end

      def duration_given?
        @attributes.key?(:duration_minutes) || @attributes.key?(:duration_string)
      end

      # nil: the ticket was not part of the input. A Ticket: assign it (nil clears
      # it). An Outcome: the input names no reachable ticket of this organisation,
      # or one in another project.
      def ticket_change
        return nil unless @attributes.key?(:ticket_id)

        raw = @attributes[:ticket_id].to_s.strip
        return nil if raw.empty?

        return failure(:ticket_not_found) unless ::Lalabase::Uuid.valid?(raw)

        ticket = ActsAsTenant.without_tenant do
          ::Ticket.where(organisation_id: @session.organisation_id, id: raw).first
        end
        return failure(:ticket_not_found) if ticket.nil?
        return failure(:use_move_or_rebook) if ticket.project_id != @session.project_id

        ticket
      end

      # Core Booking validates the whole input. Supplied values are the caller's,
      # absent ones only serve the validation (their normalised result is ignored
      # below), so a partial edit never rewrites a value it did not mention.
      def booking_for
        span = @session.plus_time_session_span
        start_time = @attributes.key?(:start_time) ? @attributes[:start_time] : span&.start_time
        end_time = @attributes.key?(:end_time) ? @attributes[:end_time] : span&.end_time
        duration_string = @attributes[:duration_string]
        duration_minutes = @attributes[:duration_minutes]
        # Nothing said about duration or times: the stored duration keeps the
        # core rule satisfied, and attributes_from does not write it back.
        duration_minutes = @session.duration if !times_given? && !duration_given?

        Booking.parse(
          actor: @actor,
          start_time: start_time, end_time: end_time,
          duration_string: duration_string, duration_minutes: duration_minutes,
          fallback_duration_minutes: duration_given? ? nil : @session.duration,
          occurred_on: @attributes[:occurred_on],
          description: @attributes.fetch(:description, @session.description),
          customer_description: @attributes.fetch(:customer_description, @session.customer_description),
          tags: @attributes.key?(:tags) ? @attributes[:tags] : Booking::TAGS_ABSENT
        )
      end

      # The normalised values the actor writes. Only supplied fields are included:
      # duration and occurred_on come from Booking (its day/format rules), the two
      # texts from its blank-normalisation; the derived duration of a start/end
      # edit is always written.
      def attributes_from(booking, ticket)
        built = booking.build(ticket: carrier_for(ticket))
        attributes = {}
        attributes[:duration] = built.duration if times_given? || duration_given?
        attributes[:occurred_on] = built.occurred_on if @attributes.key?(:occurred_on)
        attributes[:description] = built.description if @attributes.key?(:description)
        attributes[:customer_description] = built.customer_description if @attributes.key?(:customer_description)
        apply_subject(attributes, ticket)
        attributes
      end

      # Booking anchors its unsaved session on a ticket for project/organisation.
      # A ticket-less booking has none, so an unsaved carrier supplies the two
      # fields; it is never saved.
      def carrier_for(ticket)
        return ticket if ticket
        return @session.ticket if @session.ticket

        # Ticket has acts_as_tenant; build the throwaway carrier under the
        # booking's own organisation (the callers run inside its tenant too).
        ActsAsTenant.with_tenant(@session.organisation) do
          ::Ticket.new(project: @session.project, organisation: @session.organisation)
        end
      end

      # A ticket and a meeting are mutually exclusive subjects: assigning a ticket
      # clears a meeting, and clearing a ticket leaves the meeting intact.
      def apply_subject(attributes, ticket)
        return unless @attributes.key?(:ticket_id)

        attributes[:ticket_id] = ticket&.id
        attributes[:meeting_id] = nil if ticket
      end

      def failure(refusal, message = nil)
        Outcome.new(refusal: refusal, message: message)
      end
    end
  end
end
