# frozen_string_literal: true

module LalabasePlus
  # The one place every core hook of the engine is registered
  # (plus/UPSTREAM_SYNC.md, "Hooks into core behaviour and the web UI").
  #
  # Nothing is registered yet: S0 only mounts the engine. Each later step adds
  # its hook here, together with the contract spec that fails when the core
  # thing it attaches to changes.
  module Hooks
    def self.install!
      true
    end
  end
end
