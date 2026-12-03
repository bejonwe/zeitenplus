# frozen_string_literal: true

require_relative '../../../engine_helper'

# R5 — move_ticket on MCP+. The tool is the REST move's twin: same rule object,
# same refusals, plus dry_run. It is executed directly here (the seam's gates are
# covered by the MCP+ request spec), so the examples pin the arguments, the
# source lookup and what the tool writes — or does not write.
RSpec.describe LalabasePlus::Tools::MoveTicket, type: :service do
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
  let!(:time_session) do
    in_tenant do
      create(:time_session, ticket: ticket, project: source_project, organisation: organisation, creator: user)
    end
  end

  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:context) do
    Lalabase::Tools::Context.new(
      actor: user, organisation: organisation, project: source_project, chat: nil,
      authorization: Lalabase::Tools::AuthorizationRecorder.new, token: token
    )
  end

  def in_tenant(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  def execute(arguments)
    in_tenant { described_class.execute(args: arguments, context: context) }
  end

  def payload(result)
    JSON.parse(result.content)
  end

  describe 'dry_run' do
    it 'returns the impact and writes nothing' do
      result = execute(ticket_id: ticket.id, target_project_id: target_project.id, dry_run: true)

      expect(result).to be_success
      data = payload(result)
      expect(data['dry_run']).to be(true)
      expect(data['time_sessions_count']).to eq(1)
      expect(data['target_project']).to eq('id' => target_project.id, 'name' => target_project.name)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end
  end

  describe 'moving' do
    it 'moves by ticket_id and answers with the new number and project' do
      result = execute(ticket_id: ticket.id, target_project_id: target_project.id)

      expect(result).to be_success
      data = payload(result)
      moved = in_tenant { ticket.reload }
      expect(moved.project_id).to eq(target_project.id)
      expect(data['number']).to eq(moved.number)
      expect(data['project']).to eq('id' => target_project.id, 'name' => target_project.name)
      expect(in_tenant { TimeSession.where(ticket_id: ticket.id).pluck(:project_id).uniq })
        .to eq([target_project.id])
    end

    it 'moves by number, the address users see' do
      result = execute(number: "##{ticket.number}", target_project_id: target_project.id)

      expect(result).to be_success
      expect(in_tenant { ticket.reload.project_id }).to eq(target_project.id)
    end

    it 'refuses the current project with same_project' do
      result = execute(ticket_id: ticket.id, target_project_id: source_project.id)

      expect(result).not_to be_success
      expect(result.reason).to eq(:same_project)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end

    it 'refuses a hierarchy with has_hierarchy' do
      in_tenant do
        create(:ticket, project: source_project, organisation: organisation, creator: user, parent: ticket)
      end

      result = execute(ticket_id: ticket.id, target_project_id: target_project.id)

      expect(result).not_to be_success
      expect(result.reason).to eq(:has_hierarchy)
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end

    it 'answers like a missing project when the target is outside the token reach' do
      scoped = create_plus_token(user: user, organisation: organisation, read_only: false,
                                 projects: [source_project])
      scoped_context = Lalabase::Tools::Context.new(
        actor: user, organisation: organisation, project: source_project, chat: nil,
        authorization: Lalabase::Tools::AuthorizationRecorder.new, token: scoped
      )

      result = in_tenant do
        described_class.execute(args: { ticket_id: ticket.id, target_project_id: target_project.id },
                                context: scoped_context)
      end

      expect(result).to be_success
      expect(result.kind).to eq(:empty)
      expect(result.content).to eq('No project found.')
      expect(in_tenant { ticket.reload.project_id }).to eq(source_project.id)
    end
  end

  describe 'arguments' do
    it 'requires a ticket address' do
      result = execute(target_project_id: target_project.id)

      expect(result).not_to be_success
      expect(result.code).to eq(:invalid_input)
    end

    it 'requires a target project' do
      result = execute(ticket_id: ticket.id)

      expect(result).not_to be_success
      expect(result.code).to eq(:invalid_input)
    end

    it 'refuses unknown arguments instead of ignoring them' do
      result = execute(ticket_id: ticket.id, target_project_id: target_project.id, force: true)

      expect(result).not_to be_success
      expect(result.code).to eq(:invalid_input)
    end

    it 'answers an unknown ticket like a missing one' do
      result = execute(ticket_id: SecureRandom.uuid, target_project_id: target_project.id)

      expect(result).to be_success
      expect(result.kind).to eq(:empty)
      expect(result.content).to eq('No ticket found.')
    end
  end
end
