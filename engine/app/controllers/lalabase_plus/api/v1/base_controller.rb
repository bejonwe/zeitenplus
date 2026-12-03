# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # Base for every /api/plus/v1 controller. Inherits the core API base, so
      # token authentication, the read-only write gate, Pundit tripwire,
      # idempotency and the one error body are exactly those of /api/v1.
      class BaseController < ::Api::V1::BaseController
        private

        # R9: an organisation admin write (project, status option, tag rename/
        # merge/delete) needs the plus permission on top of the token's write
        # flag and the user's Pundit policy. Controllers declare it with
        # `before_action :require_admin_writes!`.
        def require_admin_writes!
          return if LalabasePlus::Permissions.admin_writes?(current_token)

          skip_authorization
          render_error(error: 'forbidden', code: 'admin_required', status: :forbidden)
        end
      end
    end
  end
end
