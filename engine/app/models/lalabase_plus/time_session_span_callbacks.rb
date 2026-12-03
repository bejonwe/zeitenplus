# frozen_string_literal: true

module LalabasePlus
  # Tier A hook (plus/UPSTREAM_SYNC.md): every write that goes through
  # `TimeSession#save` — the web form through `Actors::SaveTimeSession`, the
  # REST and MCP booking rules, billing-group updates — keeps the sidecar span
  # consistent. `after_save` rather than `after_commit`, so the span change is
  # part of the actor's transaction: if the write rolls back, the span change
  # does too.
  #
  # A duration change keeps the start and moves the end (R1 §3). The span model
  # decides what the new end is, including the past-midnight drop; this concern
  # only finds the span and asks it.
  module TimeSessionSpanCallbacks
    extend ActiveSupport::Concern

    included do
      has_one :plus_time_session_span,
              class_name: 'LalabasePlus::TimeSessionSpan',
              foreign_key: :time_session_id,
              inverse_of: :time_session

      after_save :plus_sync_time_session_span
    end

    private

    def plus_sync_time_session_span
      # Only a save that actually changed the duration can make the span stale,
      # and only an UPDATE can: a row that has just been created has no span yet
      # (the booking path writes it afterwards), and looking one up for every
      # created row is an N+1 on every bulk import.
      return unless saved_change_to_duration?
      return if previously_new_record?

      span = LalabasePlus::TimeSessionSpan.find_by(time_session_id: id)
      return if span.nil?

      span.sync_end_from_duration!(duration)
    end
  end
end
