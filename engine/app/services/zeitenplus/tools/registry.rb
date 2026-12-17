# frozen_string_literal: true

module Zeitenplus
  module Tools
    # The plus tool list, appended after every core tool on MCP+.
    #
    # HARD RULE (engine/CONVENTIONS.md): new
    # tools are appended at the end; a plus tool never reuses a core tool name.
    # Both are pinned by spec/contracts/mcp_surface_spec.rb, so a collision with
    # a tool upstream adds later fails loudly on the next sync.
    #
    # Steps add their tool classes here, in their own commit, in plan order.
    module Registry
      MCP = [
        Zeitenplus::Tools::SetTicketTags,
        Zeitenplus::Tools::MoveTicket,
        Zeitenplus::Tools::ListTimeSessions,
        Zeitenplus::Tools::UpdateTimeSession,
        Zeitenplus::Tools::DeleteTimeSession,
        Zeitenplus::Tools::CreateProject,
        Zeitenplus::Tools::UpdateProject,
        Zeitenplus::Tools::UpsertStatusOption,
        Zeitenplus::Tools::MergeStatusOption,
        Zeitenplus::Tools::ListTags,
        Zeitenplus::Tools::RenameTag,
        Zeitenplus::Tools::MergeTags,
        Zeitenplus::Tools::DeleteTag,
        Zeitenplus::Tools::ReplyByEmail,
        Zeitenplus::Tools::CreateTicketPlus,
        Zeitenplus::Tools::CreateTimeSessionPlus,
        Zeitenplus::Tools::ListSubtasks,
        Zeitenplus::Tools::BillTimeSessions
      ].freeze
    end
  end
end
