# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # POST /api/plus/v1/tickets/:ticket_id/posts
      #
      # The core comment endpoint (POST /api/v1/tickets/:id/posts) plus the one
      # thing the n8n pipeline needs: external refs stored with the comment. The
      # write is the core's own rule (Posts::Comment over Actors::SavePost), so
      # activity, notifications and embeddings stay identical.
      #
      # The ref is stored on the comment it arrived with. The outbound reply
      # reads the latest inbound id across the ticket AND its comments
      # (ExternalRefs::Latest), so a reply to a comment still finds it.
      class PostsController < BaseController
        include ::Api::V1::ReadableTicket

        idempotent :create

        def create
          with_readable_ticket(params[:ticket_id]) do |ticket|
            comment = ::Posts::Comment.parse(**comment_input)
            next render_comment_refusal(comment.refusal) if comment.refused?

            post = nil
            result = nil
            begin
              ActiveRecord::Base.transaction do
                post = comment.build(ticket: ticket, current_user: current_user)
                authorize post, :create?
                result = comment.save
                raise ActiveRecord::Rollback unless result.success?

                LalabasePlus::ExternalRefs::Record.call(record: post, refs: external_refs)
              end
            rescue LalabasePlus::ExternalRefs::Record::Invalid => e
              next render_ref_refusal(e.code)
            rescue ActiveRecord::RecordInvalid => e
              next render_error(error: 'validation_failed', errors: e.record.errors.full_messages,
                                status: :unprocessable_entity)
            end

            if result&.success?
              render json: { data: serialize(post) }, status: :created
            else
              render_comment_failure(result)
            end
          end
        end

        private

        # Without format (and with html) an empty body stays the model's refusal,
        # answered after the write check, exactly like the core endpoint.
        def comment_input
          fields = { body: params[:body], is_private: private_value }
          fields[:format] = params[:format] if params.key?(:format)
          fields
        end

        # `private` is the name this endpoint documents; `is_private` stays
        # accepted so a caller moving from the core endpoint keeps working.
        def private_value
          params.key?(:private) ? params[:private] : params[:is_private]
        end

        def external_refs
          raw = params[:external_refs]
          return [] if raw.nil?

          raise ActionController::ParameterMissing, :external_refs unless raw.is_a?(Array)

          raw.map do |entry|
            next {} unless entry.respond_to?(:[])

            { kind: entry[:kind], value: entry[:value] }
          end
        end

        def render_comment_refusal(refusal)
          render_error(error: 'validation_failed', errors: [I18n.t("services.post_comment.#{refusal}")],
                       status: :unprocessable_entity)
        end

        def render_ref_refusal(code)
          render_error(error: 'validation_failed', code: code.to_s,
                       message: I18n.t("lalabase_plus.errors.#{code}"),
                       status: :unprocessable_entity)
        end

        def render_comment_failure(result)
          return render_error(error: 'internal_error', status: :internal_server_error) if result&.code == :internal_error

          render_error(error: 'validation_failed', errors: result&.errors || [], status: :unprocessable_entity)
        end

        def serialize(post)
          {
            id: post.id,
            ticket_id: post.ticket_id,
            author: { id: post.user_id, name: post.user&.display_name },
            body_html: post.content&.body&.to_html,
            body_text: post.plain_text_version,
            is_private: post.is_private?,
            visible_to_user_id: post.visible_to_user_id,
            created_at: post.created_at.iso8601,
            updated_at: post.updated_at.iso8601
          }
        end
      end
    end
  end
end
