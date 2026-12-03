# frozen_string_literal: true

module LalabasePlus
  module Webhooks
    # One signed JSON webhook to the configured n8n endpoint.
    #
    # The signature is HMAC-SHA256 over the exact body bytes, hex encoded, in
    # `X-Plus-Signature`, so n8n can verify that the call came from this
    # instance and not from somebody who knows the URL.
    class SignedDelivery
      class DeliveryFailed < StandardError; end

      OPEN_TIMEOUT = 5
      READ_TIMEOUT = 15

      def self.call(url:, payload:, secret:)
        new(url: url, payload: payload, secret: secret).call
      end

      def self.signature(secret:, body:)
        OpenSSL::HMAC.hexdigest('SHA256', secret.to_s, body)
      end

      def initialize(url:, payload:, secret:)
        @url = url.to_s
        @body = JSON.generate(payload)
        @secret = secret.to_s
      end

      def call
        uri = URI.parse(@url)
        request = build_request(uri)
        response = Net::HTTP.start(uri.host, uri.port,
                                   use_ssl: uri.scheme == 'https',
                                   open_timeout: OPEN_TIMEOUT,
                                   read_timeout: READ_TIMEOUT) do |http|
          http.request(request)
        end
        raise DeliveryFailed, "webhook answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        response
      rescue URI::InvalidURIError, SocketError, SystemCallError, Timeout::Error => e
        raise DeliveryFailed, e.class.name
      end

      private

      def build_request(uri)
        request = Net::HTTP::Post.new(uri)
        request['Content-Type'] = 'application/json'
        request['X-Plus-Signature'] = self.class.signature(secret: @secret, body: @body)
        request.body = @body
        request
      end
    end
  end
end
