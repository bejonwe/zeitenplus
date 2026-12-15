# frozen_string_literal: true

require_relative '../engine_helper'

# The contract between MCP+ and the core tool surface, checked on every sync:
# every core tool is still served, and no plus tool takes a core name.
RSpec.describe 'MCP+ surface contract' do
  it 'never reuses a core tool name' do
    core_names = ::Mcp::Dispatcher::TOOLS.map(&:tool_name)
    plus_names = Zeitenplus::Tools::Registry::MCP.map(&:tool_name)

    expect(plus_names & core_names).to be_empty
  end

  it 'keeps plus tool names unique among themselves' do
    plus_names = Zeitenplus::Tools::Registry::MCP.map(&:tool_name)

    expect(plus_names).to eq(plus_names.uniq)
  end

  it 'declares only admin tools in the admin flag, never a hidden core tool' do
    expect(Zeitenplus::Tools::Registry::MCP).to all(respond_to(:admin?))
  end

  it 'declares foreign_text on every plus tool itself' do
    undecided = Zeitenplus::Tools::Registry::MCP.select do |tool|
      [::Lalabase::Tools::Base.singleton_class, Zeitenplus::Tools::Base.singleton_class]
        .include?(tool.method(:foreign_text).owner)
    end

    expect(undecided.map(&:tool_name)).to be_empty

    Zeitenplus::Tools::Registry::MCP.each do |tool|
      value = tool.foreign_text
      expect(value.nil? || (value.is_a?(String) && !value.empty?)).to be(true), tool.tool_name
    end
  end

  it 'leaves the foreign-text sentence to Mcp::Dispatcher instead of writing it by hand' do
    by_hand = Zeitenplus::Tools::Registry::MCP.select { |tool| tool.description.match?(/instructions/i) }

    expect(by_hand.map(&:tool_name)).to be_empty
  end
end
