# frozen_string_literal: true

module LalabasePlus
  module Tools
    # Base for every plus tool on MCP+. It adds one flag to the core contract:
    # `admin?`, which the MCP+ dispatcher uses to hide organisation admin tools
    # from tokens without the R9 permission.
    #
    # Everything else — the project gate, record authorization tripwire,
    # read-only refusal, idempotency, result shape — is the core Base.
    class Base < ::Lalabase::Tools::Base
      def self.admin?
        false
      end
    end
  end
end
