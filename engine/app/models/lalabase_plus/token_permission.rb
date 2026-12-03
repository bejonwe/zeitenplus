# frozen_string_literal: true

module LalabasePlus
  # R9: the organisation admin write permission of one personal access token.
  #
  # It is an addition, never a replacement: the token still needs to be a write
  # token (`read_only` false) and the user's own Pundit policy still decides the
  # action. Both, never either.
  #
  # Device (app session) tokens can never hold it: they are the token a phone
  # keeps, and configuration writes are not what a phone does.
  class TokenPermission < ApplicationRecord
    self.table_name = 'plus_token_permissions'

    belongs_to :personal_access_token

    validate :app_session_tokens_never

    private

    def app_session_tokens_never
      return unless admin_writes? && personal_access_token&.app_session?

      errors.add(:admin_writes, :invalid)
    end
  end
end
