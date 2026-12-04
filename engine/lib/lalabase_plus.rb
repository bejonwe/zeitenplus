# frozen_string_literal: true

# The lalabase_plus engine: additive REST API, MCP+ tools and web time-span
# features kept outside upstream core files (docs/UPGRADING.md).
#
# Loaded by overlay/config/initializers/lalabase_plus.rb.
module LalabasePlus
  # `LALABASE_PLUS=0` turns the engine off for one boot, so a bug can be
  # bisected against untouched upstream behaviour.
  ENV_FLAG = 'LALABASE_PLUS'
  DISABLED_VALUE = '0'

  def self.enabled?(env = ENV)
    env[ENV_FLAG].to_s.strip != DISABLED_VALUE
  end
end

require 'lalabase_plus/version'
require 'lalabase_plus/engine' if defined?(Rails::Engine)
