# frozen_string_literal: true

require_relative '../../../engine_helper'

# R5 — move_ticket over MCP+ end to end. The tool spec pins its own behaviour;
# this one pins the seam around it: the injected source project_id, the target
# project inside the token's reach, and that dry_run writes nothing on the wire.
RSpec.describe 'MCP+ move_ticket', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) do
    user = create(:user)
    in_tenant do
      create(:membership, user: user, organisation: organisation,
                          role: create(:admin_role, organisation: organisation), active: true)
    end
    user
  end
  let(:source_project) { in_tenant { create(:project, organisation: organisation) } }
  let(:target_project) { in_tenant { create(:project, organisation: organisation) } }
  let!(:ticket) do
    in_tenant { create(:ticket, project: source_project, organisation: organisation, creator: user) }
  end

  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }

  def in_tenant(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def call_tool(arguments, with: token)
    body = { jsonrpc: '2.0', id: 1, method: 'tools/call',
             params: { name: 'move_ticket', arguments: arguments } }.to_json
    post '/api/plus/mcp', params: body,
                          headers: plus_auth_headers(with).merge('Content-Type' => 'application/json')
    json_body['result']
  end

  def payload(result)
    JSON.parse(result.dig('content', 0, 'text'))
  end

  it 'returns the impact for dry_run and writes nothing' do
    result = call_tool({ project_id: source_project.id, ticket_id: ticket.id,
                         target_project_id: target_project.id, dry_run: true })

    expect(result['isError']).to be_falsey
    data = payload(result)
    expect(data['dry_run']).to be(true)
    expect(data['time_sessions_count']).to eq(0)
    expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
  end

  it 'moves the ticket and answers with its new number and project' do
    result = call_tool({ project_id: source_project.id, ticket_id: ticket.id,
                         target_project_id: target_project.id })

    expect(result['isError']).to be_falsey
    data = payload(result)
    moved = in_tenant { ticket.reload }
    expect(moved.project_id).to eq(target_project.id)
    expect(data['number']).to eq(moved.number)
    expect(data['project']).to eq('id' => target_project.id, 'name' => target_project.name)
  end

  it 'answers like a missing project for a target outside the token reach' do
    scoped = create_plus_token(user: user, organisation: organisation, read_only: false,
                               projects: [source_project])

    result = call_tool({ project_id: source_project.id, ticket_id: ticket.id,
                         target_project_id: target_project.id }, with: scoped)

    expect(result.dig('content', 0, 'text')).to eq('No project found.')
    expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
  end
end
