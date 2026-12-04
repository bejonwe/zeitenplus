# frozen_string_literal: true

# Loads the zeitenplus engine — API, MCP+ and web span features kept in
# plus/engine so upstream files stay untouched (docs/UPGRADING.md).
#
# ZEITENPLUS=0 boots the application without the engine, which allows
# bisecting bugs against untouched upstream behaviour.
plus_lib = Rails.root.join('plus/engine/lib').to_s
$LOAD_PATH.unshift(plus_lib) unless $LOAD_PATH.include?(plus_lib)
require 'zeitenplus'

if Zeitenplus.enabled?
  require 'zeitenplus/boot'
  Zeitenplus::Boot.install!(Rails.application)
end
