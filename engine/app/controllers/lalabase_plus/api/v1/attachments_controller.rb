# frozen_string_literal: true

module LalabasePlus
  module Api
    module V1
      # POST /api/plus/v1/posts/:post_id/attachments (multipart, one file)
      #
      # Attaches to an existing comment, with the same size and content-type
      # limits as the web upload (Posts::AttachmentUpload) and the same
      # authorization as reading and writing that comment's ticket. A comment
      # the holder may not read answers 404, never 403 (the core posts#show rule).
      #
      # Idempotency is by key AND file digest: a retry of the same bytes replays
      # the first answer, a different file with the same key is a mismatch.
      class AttachmentsController < BaseController
        idempotent :create

        def create
          organisation, project_id = address
          with_organisation_scope(organisation) do
            raise ActiveRecord::RecordNotFound unless current_token.reach.project_id?(organisation.id, project_id)

            post = Post.find(params[:post_id])
            raise ActiveRecord::RecordNotFound unless Pundit.policy!(current_user, post).show?

            authorize post, :show?
            authorize post.ticket, :update?

            outcome = LalabasePlus::Posts::AttachmentUpload.call(post: post, file: params[:file])
            if outcome.success?
              render json: { data: serialize(outcome.document) }, status: :created
            else
              render_error(error: 'validation_failed', code: outcome.code.to_s,
                           message: I18n.t("lalabase_plus.errors.#{outcome.code}"),
                           errors: outcome.errors, status: :unprocessable_entity)
            end
          end
        end

        private

        # Read without the tenant: the organisation and project decide whether
        # the tenant may be opened at all (the same shape as with_readable_ticket).
        def address
          found = ActsAsTenant.without_tenant do
            Post.joins(:ticket).where(id: params[:post_id]).pick('posts.organisation_id', 'tickets.project_id')
          end
          raise ActiveRecord::RecordNotFound if found.nil?

          [Organisation.find(found[0]), found[1]]
        end

        # The shape Tickets::Serializer#post_attachments hands out:
        # id, filename, content_type, byte_size. No URL, as on the core surface.
        def serialize(document)
          blob = document.post_document_file&.blob
          raise ActiveRecord::RecordNotFound if blob.nil?

          { id: document.id, filename: blob.filename.to_s, content_type: blob.content_type,
            byte_size: blob.byte_size }
        end

        # A multipart body has no repeatable fingerprint (the temp path changes),
        # so the file is reduced to name, size and digest. The core note asks for
        # exactly this when an upload endpoint arrives.
        def idempotency_fingerprint_args
          file = params[:file]
          digest = file.respond_to?(:tempfile) ? Digest::SHA256.file(file.tempfile.path).hexdigest : nil

          {
            'method' => request.request_method,
            'path' => request.path,
            'params' => request.request_parameters.except('file'),
            'file' => { 'name' => file&.original_filename, 'size' => file&.size, 'sha256' => digest }
          }
        end
      end
    end
  end
end
