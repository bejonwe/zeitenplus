# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # One edit of one booking, shared by PATCH /api/plus/v1/time_sessions/:id and
    # the MCP+ tool update_time_session.
    #
    # The parsing rules stay the core's: duration and occurred_on go through
    # TimeSessions::Booking, the same object POST /api/v1/time_sessions books by,
    # and the write goes through Actors::SaveTimeSession (its billed guards and
    # transaction included). This object adds only what an EDIT needs:
    #
    #   * partial input — absent attributes keep their current value, and the
    #     date/duration are only re-normalised when they were supplied, so an
    #     unrelated description edit can never shift a stored day;
    #   * a ticket may be re-assigned inside the same project; a ticket of
    #     another project is refused with use_move_or_rebook (the entry cannot
    #     change project through this endpoint);
    #   * a billed entry is refused before anything is written.
    #
    # Rights are the caller's: the REST controller and the MCP tool authorize the
    # record through TimeSessionPolicy (:update? / :destroy?) before calling in.
    class Amendment
      Outcome = Struct.new(:session, :refusal, :errors, keyword_init: true) do
        def success?
          refusal.nil?
        end
      end

      # Attributes this endpoint accepts. The limitations are deliberate: start/end
      # and tags belong to later plan steps (S7, S5), project moves to the move
      # flow, and billed/creator/organisation are never caller-controlled.
      FIELDS = %i[occurred_on duration_minutes description customer_description ticket_id].freeze

      def self.call(session:, actor:, attributes:)
        new(session: session, actor: actor, attributes: attributes).call
      end

      # The text of a refusal, in the one vocabulary both surfaces answer with.
      # Booking refusals keep the core wording (they are the same rules); the
      # edit-only refusals live in the engine's locale files. An unexpected actor
      # code (a concurrently moved meeting) falls back to its name rather than a
      # missing-translation error.
      EDIT_REFUSALS = %i[billed use_move_or_rebook ticket_not_found].freeze

      def self.refusal_text(refusal)
        if ::TimeSessions::Booking::REFUSALS.include?(refusal)
          I18n.t("services.time_session_booking.#{refusal}")
        elsif EDIT_REFUSALS.include?(refusal)
          I18n.t("lalabase_plus.time_sessions.#{refusal}")
        else
          refusal.to_s
        end
      end

      def initialize(session:, actor:, attributes:)
        @session = session
        @actor = actor
        @attributes = attributes.to_h.symbolize_keys.slice(*FIELDS)
      end

      def call
        return failure(:billed) if @session.billed?

        ticket = ticket_change
        return ticket if ticket.is_a?(Outcome)

        booking = booking_for
        return failure(booking.refusal) if booking.refused?

        save(attributes_from(booking, ticket))
      end

      private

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
        ::TimeSessions::Booking.parse(
          actor: @actor,
          duration_minutes: @attributes.fetch(:duration_minutes, @session.duration),
          occurred_on: @attributes[:occurred_on],
          description: @attributes.fetch(:description, @session.description),
          customer_description: @attributes.fetch(:customer_description, @session.customer_description)
        )
      end

      # The normalised values the actor writes. Only supplied fields are included:
      # duration and occurred_on come from Booking (its day/format rules), the two
      # texts from its blank-normalisation.
      def attributes_from(booking, ticket)
        built = booking.build(ticket: carrier_for(ticket))
        attributes = {}
        attributes[:duration] = built.duration if @attributes.key?(:duration_minutes)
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

      def save(attributes)
        result = ::Actors::SaveTimeSession.call(
          time_session: @session, attributes: attributes,
          group_change: { requested: false, group: nil }, current_user: @actor
        )
        return Outcome.new(session: result.resource) if result.success?

        Outcome.new(refusal: result.code, errors: Array(result.errors))
      end

      def failure(refusal)
        Outcome.new(refusal: refusal)
      end
    end
  end
end
