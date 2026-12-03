# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # GET /api/plus/v1/external_refs?kind=email_message_id&value=...
      #
      # The n8n pipeline's dedup and reply lookup: one external id answers the
      # ticket or comment it was stored on. The reference and the record are
      # both filtered by the token's reach and the reader's policy, so an id
      # outside either answers the same 404 as an unknown one.
      class ExternalRefsController < BaseController
        def show
          if params[:kind].blank? || params[:value].blank?
            skip_authorization
            return render_error(error: 'bad_request', code: 'invalid_input',
                                message: I18n.t('lalabase_plus.errors.kind_and_value_required'),
                                status: :bad_request)
          end

          found = LalabasePlus::ExternalRefs::Lookup.call(
            user: current_user, token: current_token,
            kind: params[:kind], value: params[:value]
          )
          raise ActiveRecord::RecordNotFound if found.nil?

          ref, record = found
          with_organisation_scope(Organisation.find(ref.organisation_id)) do
            authorize record, :show?
            render json: { data: payload(ref, record) }
          end
        end

        private

        def payload(ref, record)
          { kind: ref.kind, value: ref.value, record: record_payload(record) }
        end

        def record_payload(record)
          case record
          when Ticket
            {
              type: 'ticket', id: record.id, number: record.number,
              project: { id: record.project_id, name: record.project&.name }
            }
          when Post
            {
              type: 'post', id: record.id, ticket_id: record.ticket_id,
              ticket_number: record.ticket&.number
            }
          end
        end
      end
    end
  end
end
