# frozen_string_literal: true

module LalabasePlus
  module Tools
    # The plus tool list, appended after every core tool on MCP+.
    #
    # HARD RULE (plus/IMPLEMENTATION_PLAN.md, "How to work every step"): new
    # tools are appended at the end; a plus tool never reuses a core tool name.
    # Both are pinned by spec/contracts/mcp_surface_spec.rb, so a collision with
    # a tool upstream adds later fails loudly on the next sync.
    #
    # Steps add their tool classes here, in their own commit, in plan order.
    module Registry
      MCP = [
        LalabasePlus::Tools::SetTicketTags,
        LalabasePlus::Tools::MoveTicket,
        LalabasePlus::Tools::ListTimeSessions,
        LalabasePlus::Tools::UpdateTimeSession,
        LalabasePlus::Tools::DeleteTimeSession,
        LalabasePlus::Tools::CreateProject,
        LalabasePlus::Tools::UpdateProject,
        LalabasePlus::Tools::UpsertStatusOption,
        LalabasePlus::Tools::MergeStatusOption,
        LalabasePlus::Tools::ListTags,
        LalabasePlus::Tools::RenameTag,
        LalabasePlus::Tools::MergeTags,
        LalabasePlus::Tools::DeleteTag,
        LalabasePlus::Tools::ReplyByEmail,
        LalabasePlus::Tools::CreateTicketPlus,
        LalabasePlus::Tools::CreateTimeSessionPlus
      ].freeze
    end
  end
end
