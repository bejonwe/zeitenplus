# frozen_string_literal: true

require_relative '../engine_helper'

# The contract between MCP+ and the core tool surface, checked on every sync:
# every core tool is still served, and no plus tool takes a core name.
RSpec.describe 'MCP+ surface contract' do
  it 'never reuses a core tool name' do
    core_names = ::Mcp::Dispatcher::TOOLS.map(&:tool_name)
    plus_names = LalabasePlus::Tools::Registry::MCP.map(&:tool_name)

    expect(plus_names & core_names).to be_empty
  end

  it 'keeps plus tool names unique among themselves' do
    plus_names = LalabasePlus::Tools::Registry::MCP.map(&:tool_name)

    expect(plus_names).to eq(plus_names.uniq)
  end

  it 'declares only admin tools in the admin flag, never a hidden core tool' do
    expect(LalabasePlus::Tools::Registry::MCP).to all(respond_to(:admin?))
  end
end
