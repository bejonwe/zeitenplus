# frozen_string_literal: true

module LalabasePlus
  # Who may make organisation-level admin writes through MCP+ and /api/plus
  # (R9). The placeholder answer is a hard "no": S8 adds the per-token grant and
  # changes this one method, so no endpoint can accidentally ship admin writes
  # before the permission exists.
  module Permissions
    def self.admin_writes?(_token)
      false
    end
  end
end
