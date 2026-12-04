# frozen_string_literal: true

# The zeitenplus engine: additive REST API, MCP+ tools and web time-span
# features kept outside upstream core files (docs/UPGRADING.md).
#
# Loaded by overlay/config/initializers/zeitenplus.rb.
module Zeitenplus
  # `ZEITENPLUS=0` turns the engine off for one boot, so a bug can be
  # bisected against untouched upstream behaviour.
  ENV_FLAG = 'ZEITENPLUS'
  DISABLED_VALUE = '0'

  def self.enabled?(env = ENV)
    env[ENV_FLAG].to_s.strip != DISABLED_VALUE
  end
end

require 'zeitenplus/version'
require 'zeitenplus/engine' if defined?(Rails::Engine)
