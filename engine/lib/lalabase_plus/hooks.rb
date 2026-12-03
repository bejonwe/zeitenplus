# frozen_string_literal: true

module LalabasePlus
  # The one place every core hook of the engine is registered
  # (plus/UPSTREAM_SYNC.md, "Hooks into core behaviour and the web UI").
  #
  # Every hook listed here has a contract spec that fails when the core thing it
  # attaches to changes:
  #
  # * S7.1 — `TimeSessionSpanCallbacks` intercepts every `TimeSession#save`.
  module Hooks
    def self.install!
      install_time_session_span_callbacks
      true
    end

    # R1 sidecar: web, core REST, core MCP and billing all save their time
    # entries through `TimeSession#save`, so an included concern sees every
    # write without touching a core file (Tier A).
    def self.install_time_session_span_callbacks
      return if ::TimeSession.include?(LalabasePlus::TimeSessionSpanCallbacks)

      ::TimeSession.include(LalabasePlus::TimeSessionSpanCallbacks)
    end
  end
end
