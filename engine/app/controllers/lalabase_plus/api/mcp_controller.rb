# frozen_string_literal: true

module LalabasePlus
  module Api
    # POST /api/plus/mcp — MCP+.
    #
    # Same wire protocol and the same personal access token as /api/mcp: one
    # JSON-RPC request per HTTP request, no session, no SSE. Only the dispatcher
    # differs, so the token and its reach are read exactly as the core endpoint
    # reads them.
    class McpController < ::ActionController::API
      include ::Api::TokenAuthenticatable

      after_action :reset_current_attributes

      def handle
        json = LalabasePlus::Mcp::Dispatcher.new(token: current_token).handle_json(request.raw_post)

        if json.nil?
          head :accepted # a JSON-RPC notification has no response body
        else
          render body: json, content_type: 'application/json'
        end
      end

      private

      def reset_current_attributes
        Current.reset
      end

      # The core /api/mcp body (the API base adds an error code; MCP keeps this).
      def render_unauthorized
        render json: { error: 'unauthorized' }, status: :unauthorized
      end
    end
  end
end
