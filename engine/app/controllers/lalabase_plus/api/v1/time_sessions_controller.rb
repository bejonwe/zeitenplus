# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # R6 — read, filter, update and delete time entries over /api/plus/v1.
      #
      # Every action reads through the token's reach and, for a single record,
      # TimeSessionPolicy under the record's own tenant. A record outside the
      # reach, of another organisation or missing answers 404 alike.
      #
      # index opts out of the Pundit scope tripwire for the same reason core's
      # GET /api/v1/time_sessions/open does: it reads across organisations without
      # one tenant, and its rows are narrowed per organisation by the SAME object
      # TimeSessionPolicy::Scope uses (TimeSessions::ViewingScope). There is no
      # single relation a controller-level policy_scope could express here.
      class TimeSessionsController < BaseController
        idempotent :update, :destroy

        skip_after_action :verify_policy_scoped, only: :index

        # GET /api/plus/v1/time_sessions
        def index
          page = ::LalabasePlus::TimeSessions::Listing.call(
            user: current_user, reach: current_token.reach,
            from: params[:from], to: params[:to], project_id: params[:project_id],
            ticket_id: params[:ticket_id], tag: params[:tag], creator: params[:creator],
            billed: params[:billed], page: params[:page], per_page: params[:per_page]
          )

          render json: {
            data: page.rows.map { |session| ::TimeSessions::Serializer.row(session) },
            meta: {
              page: page.page,
              per_page: page.per_page,
              total: page.total,
              total_minutes: page.total_minutes
            }
          }
        rescue ::LalabasePlus::TimeSessions::Listing::InvalidArgument => e
          render_error(error: 'bad_request', message: e.message, status: :bad_request)
        end

        # GET /api/plus/v1/time_sessions/:id
        def show
          load_time_session
          within_tenant { authorize @time_session, :show? }

          render_row(@time_session)
        end

        # PATCH /api/plus/v1/time_sessions/:id
        def update
          load_time_session
          # Billed is a domain refusal, not a rights answer: the policy refuses it
          # too, but a client needs the reason ("billed"), not a bare 403. The
          # entry is already bounded by the token's reach; the tripwire is satisfied
          # explicitly because the policy is not asked on this path.
          return render_billed_refusal if @time_session.billed?

          outcome = within_tenant do
            authorize @time_session, :update?
            ::LalabasePlus::TimeSessions::Amendment.call(
              session: @time_session, actor: current_user, attributes: update_params
            )
          end

          return render_amendment_failure(outcome) unless outcome.success?

          render_row(outcome.session)
        end

        # DELETE /api/plus/v1/time_sessions/:id
        def destroy
          load_time_session
          return render_billed_refusal if @time_session.billed?

          within_tenant do
            authorize @time_session, :destroy?
            # Soft delete: the row stays for billing history, and the model's
            # default scope hides it from every list and lookup.
            @time_session.update_column(:deleted_at, Time.current)
          end

          render json: { data: { id: @time_session.id, deleted: true } }
        end

        private

        def load_time_session
          @time_session = ::LalabasePlus::TimeSessions::Lookup.call(id: params[:id], reach: current_token.reach)
          raise ActiveRecord::RecordNotFound if @time_session.nil?
        end

        def within_tenant(&block)
          ActsAsTenant.with_tenant(@time_session.organisation, &block)
        end

        def render_row(session)
          render json: { data: ::TimeSessions::Serializer.row(session) }
        end

        # The core error body vocabulary: a domain refusal keeps its name in
        # `error` and in `reason`, and is classified `refused` (the same shape the
        # MCP answer carries in `lalabase/reason`).
        def render_refusal(refusal)
          render_error(error: refusal.to_s, status: :unprocessable_entity)
        end

        # Billed is answered before Pundit (the policy refuses it as unauthorized);
        # mark the tripwire explicitly, with the record's reach already checked.
        def render_billed_refusal
          skip_authorization
          render_refusal(:billed)
        end

        def render_amendment_failure(outcome)
          if outcome.refusal == :internal_error
            # A failure the actor did not expect may name the database; never echo it.
            render_error(error: 'internal_error', status: :internal_server_error)
          elsif ::TimeSessions::Booking::REFUSALS.include?(outcome.refusal)
            render_error(error: 'validation_failed',
                         errors: [::LalabasePlus::TimeSessions::Amendment.refusal_text(outcome.refusal)],
                         status: :unprocessable_entity)
          elsif outcome.refusal == :validation_failed
            render_error(error: 'validation_failed', errors: outcome.errors,
                         status: :unprocessable_entity)
          else
            render_refusal(outcome.refusal)
          end
        end

        # The fields R6 §3 allows. A PATCH is partial: an absent key keeps its
        # value. Scalar strong params would silently drop a list/hash value (and an
        # absent-looking duration would keep the old one), so the three inputs the
        # Booking/Amendment rule must judge are passed through raw:
        # Booking refuses a non-numeric duration or an unusable date, the ticket
        # lookup refuses a non-UUID.
        def update_params
          input = params[:time_session]
          return {} if input.nil?
          raise ActionController::ParameterMissing, :time_session unless input.is_a?(ActionController::Parameters)

          permitted = input.permit(*::LalabasePlus::TimeSessions::Amendment::FIELDS).to_h.symbolize_keys
          %i[occurred_on duration_minutes ticket_id].each do |key|
            permitted[key] = input[key] if input.key?(key)
          end
          permitted
        end
      end
    end
  end
end
