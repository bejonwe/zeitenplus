# frozen_string_literal: true

# Loads the lalabase_plus engine — API, MCP+ and web span features kept in
# plus/engine so upstream files stay untouched (docs/UPGRADING.md).
#
# LALABASE_PLUS=0 boots the application without the engine, which allows
# bisecting bugs against untouched upstream behaviour.
plus_lib = Rails.root.join('plus/engine/lib').to_s
$LOAD_PATH.unshift(plus_lib) unless $LOAD_PATH.include?(plus_lib)
require 'lalabase_plus'

if LalabasePlus.enabled?
  require 'lalabase_plus/boot'
  LalabasePlus::Boot.install!(Rails.application)
end
