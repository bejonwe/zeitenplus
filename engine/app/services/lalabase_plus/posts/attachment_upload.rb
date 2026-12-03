# frozen_string_literal: true

module LalabasePlus
  module Posts
    # Attaches one file to an existing comment the way the web form does: a
    # PostDocument with `post_document_file`, followed by the same
    # PostDocumentProcessingJob (text extraction, then embeddings).
    #
    # The limits are the web upload's own, so an API caller cannot do what the
    # browser cannot:
    #   * the direct-upload ceiling (DirectUploadsGuard::MAX_BYTE_SIZE), and
    #   * on the public demo, its smaller byte limit, its content-type list and
    #     its storage budget.
    # Normal operation has no content-type list, exactly like a browser upload;
    # adding one here would be a second, drifting rule.
    class AttachmentUpload
      Outcome = Struct.new(:success, :document, :code, :errors, keyword_init: true) do
        def success? = success
      end

      def self.call(post:, file:)
        new(post: post, file: file).call
      end

      def initialize(post:, file:)
        @post = post
        @file = file
      end

      def call
        return failure(:file_required) if @file.blank? || !@file.respond_to?(:size)

        return failure(:file_too_large) if byte_size > max_byte_size
        return failure(:file_type_not_allowed) unless allowed_content_type?
        return failure(:storage_full) if demo? && Lalabase::Demo.storage_full?(byte_size)

        document = ::PostDocument.create!(post: @post, post_document_file: @file)
        # PostDocument.create! commits on its own (the caller has no outer
        # transaction), so the web's job can be handed to the queue now.
        ::PostDocumentProcessingJob.perform_later(document)

        Outcome.new(success: true, document: document, code: :ok, errors: [])
      rescue ActiveRecord::RecordInvalid => e
        failure(:invalid_file, e.record.errors.full_messages)
      end

      private

      def demo?
        Lalabase::Demo.enabled?
      end

      def byte_size
        @file.size.to_i
      end

      def max_byte_size
        return ::DirectUploadsGuard::MAX_BYTE_SIZE unless demo?

        [::DirectUploadsGuard::MAX_BYTE_SIZE, Lalabase::Demo::MAX_UPLOAD_BYTES].min
      end

      # A browser upload is restricted by the demo guard, not by a content-type
      # rule of the app. Outside the demo the door is the byte ceiling alone.
      def allowed_content_type?
        return true unless demo?

        Lalabase::Demo::UPLOAD_CONTENT_TYPES.include?(@file.content_type.to_s)
      end

      def failure(code, errors = [])
        Outcome.new(success: false, document: nil, code: code, errors: errors)
      end
    end
  end
end
