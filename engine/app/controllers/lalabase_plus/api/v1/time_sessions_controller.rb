# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # R6 — read, filter, create, update and delete time entries over
      # /api/plus/v1. S5 adds tags, S7.2 start/end times and the create route.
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
        include ::Api::V1::ReadableTicket

        idempotent :create, :update, :destroy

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
            data: page.rows.map { |session| ::LalabasePlus::TimeSessions::Serializer.row(session) },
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

        # POST /api/plus/v1/tickets/:ticket_id/time_sessions
        # Books through the shared plus rule (LalabasePlus::TimeSessions::Booking):
        # the ticket read gate runs first, then the booking's own :create? check,
        # so a refused input only ever answers for a ticket the token can read.
        def create
          with_readable_ticket(params[:ticket_id]) do |ticket, _project|
            booking = ::LalabasePlus::TimeSessions::Booking.parse(actor: current_user, **create_params)
            next render_booking_refusal(booking) if booking.refused?

            session = booking.build(ticket: ticket)
            authorize session, :create?

            outcome = booking.save(session)
            next render_write_failure(outcome) unless outcome.success?

            render json: {
              data: ::LalabasePlus::TimeSessions::Serializer.row(outcome.session),
              warnings: outcome.warnings
            }, status: :created
          end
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

          return render_write_failure(outcome) unless outcome.success?

          render json: {
            data: ::LalabasePlus::TimeSessions::Serializer.row(outcome.session),
            warnings: outcome.warnings
          }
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
          render json: { data: ::LalabasePlus::TimeSessions::Serializer.row(session) }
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

        # A booking rule refusal (duration, date, start/end, tags) keeps its code
        # in `error` so REST and MCP name the same reason. A model validation
        # stays validation_failed; an unexpected failure names no database text.
        def render_booking_refusal(booking)
          render_error(error: booking.refusal.to_s, message: booking.message,
                       status: :unprocessable_entity)
        end

        def render_write_failure(outcome)
          if outcome.refusal == :internal_error
            render_error(error: 'internal_error', status: :internal_server_error)
          elsif ::LalabasePlus::TimeSessions::Booking::REFUSALS.include?(outcome.refusal)
            render_error(error: outcome.refusal.to_s,
                         message: outcome.message ||
                                  ::LalabasePlus::TimeSessions::Amendment.refusal_text(outcome.refusal),
                         status: :unprocessable_entity)
          elsif outcome.refusal == :validation_failed
            render_error(error: 'validation_failed', errors: outcome.errors,
                         status: :unprocessable_entity)
          else
            render_refusal(outcome.refusal)
          end
        end

        # The fields R6 §3 allows plus S5 tags and S7.2 start/end. A PATCH is
        # partial: an absent key keeps its value. Scalar strong params would
        # silently drop a list/hash value (and an absent-looking duration would
        # keep the old one), so the inputs the Booking/Amendment rule must judge
        # are passed through raw: Booking refuses a non-numeric duration or an
        # unusable date/time, the ticket lookup refuses a non-UUID.
        def update_params
          input = params[:time_session]
          return {} if input.nil?
          raise ActionController::ParameterMissing, :time_session unless input.is_a?(ActionController::Parameters)

          permitted = input.permit(*(::LalabasePlus::TimeSessions::Amendment::FIELDS - [:tags]))
                           .to_h.symbolize_keys
          %i[occurred_on duration duration_minutes duration_string ticket_id start_time end_time].each do |key|
            permitted[key] = input[key] if input.key?(key)
          end
          permitted[:tags] = input[:tags] if input.key?(:tags)
          permitted
        end

        # Same shape for the create route (R6 §2, S5/S7.2): tags and the two
        # clock values are the only list-like inputs. `duration` is the MCP/plan
        # spelling of the core `duration_string`.
        def create_params
          input = params.require(:time_session)
          raise ActionController::ParameterMissing, :time_session unless input.is_a?(ActionController::Parameters)

          permitted = input.permit(:occurred_on, :duration, :duration_minutes, :duration_string, :description,
                                   :customer_description, :start_time, :end_time).to_h.symbolize_keys
          %i[occurred_on duration duration_minutes duration_string start_time end_time].each do |key|
            permitted[key] = input[key] if input.key?(key)
          end
          permitted[:tags] = input[:tags] if input.key?(:tags)
          permitted[:duration_string] = permitted.delete(:duration) if permitted.key?(:duration) && !permitted.key?(:duration_string)
          permitted
        end
      end
    end
  end
end
