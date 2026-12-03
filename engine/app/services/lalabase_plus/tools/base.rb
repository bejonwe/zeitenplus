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
      # The Result lives in the CORE Tools module, not this one: without the alias
      # an unqualified Result in a plus tool resolves to nothing (the plus module
      # is a sibling, not a subclass, of Lalabase::Tools).
      Result = ::Lalabase::Tools::Result

      def self.admin?
        false
      end
    end
  end
end
