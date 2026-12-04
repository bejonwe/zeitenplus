# frozen_string_literal: true

require 'zeitenplus/hooks'

module Zeitenplus
  # The engine's routes, tables and hooks.
  #
  # It is NOT isolated: the host application addresses its constants explicitly
  # (Zeitenplus::Api::V1::MeController), and its tables carry the plus_
  # prefix, so isolation would only add a second naming convention.
  #
  # Rails never runs this class's initializers, because the engine is required
  # from config/initializers (see Zeitenplus::Boot for why and for the
  # replacement of each one).
  class Engine < ::Rails::Engine
  end
end
