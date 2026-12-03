# frozen_string_literal: true

module LalabasePlus
  module TimeSessions
    # The Tier A controller hook of S7.4, mixed into
    # `Organisations::TimeSessionsController` by `LalabasePlus::Hooks.install!`.
    #
    # The core form posts the enhancement's two fields under their own `plus[…]`
    # key, so `time_session_params` and every core write path stay untouched. The
    # hook runs after `create`/`update`, reads `@time_session` (the controller's
    # own record) and only writes when the core save succeeded for the person
    # acting: a refused save (422), a redirect to login, or another creator's
    # record leaves the sidecar alone.
    module SpanHook
      private

      def plus_save_span
        return if response.status >= 400

        record = @time_session
        return unless record&.persisted?
        return unless record.errors.empty?
        return unless record.creator_id == current_user&.id

        plus = params[:plus]
        return unless plus.is_a?(ActionController::Parameters) || plus.is_a?(Hash)

        LalabasePlus::TimeSessions::SpanWrite.call(
          time_session: record,
          start_time: plus[:start_time],
          end_time: plus[:end_time]
        )
      end
    end
  end
end
