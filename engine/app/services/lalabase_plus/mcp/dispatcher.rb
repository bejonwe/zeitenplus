# frozen_string_literal: true

module LalabasePlus
  module Mcp
    # MCP+ — the core dispatcher with the plus tools appended.
    #
    # `build_server` is the core's single seam for the tool list: it calls
    # `super` (all core tools, unchanged and in their pinned wire order) and then
    # registers the plus tools through the core's own `register_tool`, so the
    # project gate, idempotency store, read-only refusal and result mapping stay
    # exactly the core ones.
    #
    # What a caller sees is narrowed before registration:
    #   * a read-only token sees no mutating plus tool (same rule as the core
    #     ToolCall enforces per call, stated up front so a client does not offer
    #     a write it cannot make),
    #   * a token without the plus admin permission (R9) sees no admin tool.
    class Dispatcher < ::Mcp::Dispatcher
      private

      def build_server
        server = super
        visible_plus_tools.each { |tool_class| register_tool(server, tool_class) }
        server
      end

      def visible_plus_tools
        LalabasePlus::Tools::Registry::MCP.select do |tool_class|
          next false if tool_class.mutating? && @token.read_only?

          !tool_class.respond_to?(:admin?) || !tool_class.admin? ||
            LalabasePlus::Permissions.admin_writes?(@token)
        end
      end
    end
  end
end
