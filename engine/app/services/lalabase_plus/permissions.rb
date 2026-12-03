# frozen_string_literal: true

module LalabasePlus
  # R9: who may make organisation admin writes through /api/plus and MCP+.
  #
  # The grant lives in plus_token_permissions (there is no core column), and it
  # only counts for a write token that is not a device token. The user's own
  # Pundit policy is still checked by every endpoint and tool; this permission
  # is a second, narrower gate, never a replacement.
  module Permissions
    def self.admin_writes?(token)
      return false if token.nil?
      return false if token.read_only? || token.app_session?

      TokenPermission.exists?(personal_access_token_id: token.id, admin_writes: true)
    end

    # Grants or revokes the permission. Returns the permission row.
    def self.grant_admin!(token)
      raise ArgumentError, 'a device token can never hold admin writes' if token.app_session?

      permission = TokenPermission.find_or_initialize_by(personal_access_token_id: token.id)
      permission.admin_writes = true
      permission.save!
      permission
    end

    def self.revoke_admin!(token)
      permission = TokenPermission.find_by(personal_access_token_id: token.id)
      permission&.update!(admin_writes: false)
      permission
    end
  end
end
