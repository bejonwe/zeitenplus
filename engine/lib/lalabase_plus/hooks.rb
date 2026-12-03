# frozen_string_literal: true

module LalabasePlus
  # The one place every core hook of the engine is registered
  # (plus/UPSTREAM_SYNC.md, "Hooks into core behaviour and the web UI").
  #
  # Every hook listed here has a contract spec that fails when the core thing it
  # attaches to changes:
  #
  # * S7.1 — `TimeSessionSpanCallbacks` intercepts every `TimeSession#save`.
  # * S7.4 — `SpanHook` reads the web form's `plus[start_time]`/`plus[end_time]`
  #   after the core `create`/`update` saved its entry.
  module Hooks
    def self.install!
      install_time_session_span_callbacks
      install_time_session_span_web_hook
      true
    end

    # R1 sidecar: web, core REST, core MCP and billing all save their time
    # entries through `TimeSession#save`, so an included concern sees every
    # write without touching a core file (Tier A).
    def self.install_time_session_span_callbacks
      return if ::TimeSession.include?(LalabasePlus::TimeSessionSpanCallbacks)

      ::TimeSession.include(LalabasePlus::TimeSessionSpanCallbacks)
    end

    # R1 §5 in the web form (Tier A): the controller's own create/update saved
    # the entry, so the sidecar write needs no second request and no change to
    # the core strong parameters. The filter is registered once; to_prepare
    # re-runs on reload, where the controller class is new but the module may be
    # the same.
    def self.install_time_session_span_web_hook
      controller = ::Organisations::TimeSessionsController
      controller.include(LalabasePlus::TimeSessions::SpanHook) unless controller.include?(LalabasePlus::TimeSessions::SpanHook)

      registered = controller._process_action_callbacks.any? do |callback|
        callback.kind == :after && callback.filter == :plus_save_span
      end
      return if registered

      controller.after_action :plus_save_span, only: %i[create update]
    end
  end
end
