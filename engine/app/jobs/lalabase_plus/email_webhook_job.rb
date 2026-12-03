# frozen_string_literal: true

module LalabasePlus
  # Sends the outbound-reply webhook outside the request's transaction.
  #
  # The URL and the secret are read again when the job runs (not captured in
  # the request), so a rotated secret applies to the next mail. A missing
  # configuration is the caller's refusal already; here it only skips and logs,
  # because re-raising would make the queue retry a call that cannot succeed.
  class EmailWebhookJob < ApplicationJob
    queue_as :default

    URL_KEY = 'PLUS_N8N_EMAIL_WEBHOOK_URL'
    SECRET_KEY = 'PLUS_WEBHOOK_SECRET'

    def perform(payload)
      url = ENV[URL_KEY].to_s.strip
      secret = ENV[SECRET_KEY].to_s
      if url.blank? || secret.blank?
        Rails.logger.warn('EmailWebhookJob: webhook not configured, nothing sent')
        return
      end

      Webhooks::SignedDelivery.call(url: url, payload: payload, secret: secret)
    rescue Webhooks::SignedDelivery::DeliveryFailed => e
      Rails.logger.error("EmailWebhookJob: delivery failed (#{e.message})")
      raise
    end
  end
end
