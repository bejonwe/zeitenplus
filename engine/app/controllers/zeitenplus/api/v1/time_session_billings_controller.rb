# frozen_string_literal: true

module Zeitenplus
  module Api
    module V1
      # POST /api/plus/v1/time_sessions/bill — puts time entries into the
      # Abrechnung of one invoice number and marks it billed, through the same
      # rule object and with the same JSON body as MCP+ bill_time_sessions
      # (Zeitenplus::TimeSessions::Billing).
      #
      # Admin write: the token needs the R9 grant (require_admin_writes!) on top
      # of its write flag. The user's rights are asked by the rule object through
      # this controller's Pundit `authorize`, so the tripwire holds on success; a
      # denial is the base controller's 403 forbidden. A refusal answered before
      # any policy question (bad input, an entry outside the reach) marks the
      # tripwire explicitly: nothing was read for a caller who may not.
      class TimeSessionBillingsController < BaseController
        before_action :require_admin_writes!

        idempotent :create

        # POST /api/plus/v1/time_sessions/bill
        def create
          outcome = ::Zeitenplus::TimeSessions::Billing.call(
            actor: current_user, reach: current_token.reach,
            authorize: ->(record, query) { authorize(record, query) },
            **billing_params
          )
          return render json: outcome.payload if outcome.success?

          skip_authorization unless pundit_policy_authorized?
          render_refusal(outcome)
        end

        private

        # The raw values: the rule object judges types itself (a list that is
        # not a list, a flag that is not a flag), so strong params would only
        # hide a wrong value behind an absent one.
        def billing_params
          ::Zeitenplus::TimeSessions::Billing::INPUT_KEYS.each_with_object({}) do |key, input|
            input[key] = params[key] if params.key?(key)
          end
        end

        # The core error body: sessions_not_found is the not-found class (404, as
        # every record outside the reach), every other refusal keeps its name in
        # `error` and `reason` and is classified `refused`.
        def render_refusal(outcome)
          case outcome.refusal
          when :sessions_not_found
            render_error(error: 'sessions_not_found', code: 'not_found', reason: 'sessions_not_found',
                         message: outcome.message, status: :not_found)
          when :internal_error
            render_error(error: 'internal_error', status: :internal_server_error)
          else
            render_error(error: outcome.refusal.to_s, message: outcome.message, status: :unprocessable_content)
          end
        end
      end
    end
  end
end
