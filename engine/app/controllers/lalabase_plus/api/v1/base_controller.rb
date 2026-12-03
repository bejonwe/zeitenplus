# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # Base for every /api/plus/v1 controller. Inherits the core API base, so
      # token authentication, the read-only write gate, Pundit tripwire,
      # idempotency and the one error body are exactly those of /api/v1.
      class BaseController < ::Api::V1::BaseController
      end
    end
  end
end
