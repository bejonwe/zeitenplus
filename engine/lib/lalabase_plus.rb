# frozen_string_literal: true

# The lalabaseplus engine: the fork's features for API and MCP, kept apart from
# upstream code so syncing stays a rebase (plus/UPSTREAM_SYNC.md).
#
# Loaded by config/initializers/lalabase_plus.rb, the only file the fork adds
# outside plus/.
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
