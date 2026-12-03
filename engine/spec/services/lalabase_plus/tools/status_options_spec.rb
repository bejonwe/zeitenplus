# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'MCP+ status option tools', type: :service do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_admin(organisation: organisation) }
  let(:project_a) { create_plus_project(organisation: organisation, name: 'Alpha') }
  let!(:project_b) { create_plus_project(organisation: organisation, name: 'Beta') }
  let!(:definition) { create_status_definition(project_a) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:context) { tool_context(token) }

  before { LalabasePlus::Permissions.grant_admin!(token) }

  def payload(result)
    JSON.parse(result.content)
  end

  def values
    definition.reload.allowed_values.map { |option| option['value'] }
  end

  def create_ticket(status)
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project_a, organisation: organisation, creator: user,
                      custom_attributes: { 'status' => status })
    end
  end

  describe LalabasePlus::Tools::UpsertStatusOption do
    it 'is an admin, mutating tool' do
      expect(described_class.admin?).to be(true)
      expect(described_class.mutating?).to be(true)
    end

    it 'adds a status option to one project' do
      result = described_class.execute(
        args: { project_id: project_a.id, value: 'waiting', label: 'Wartet',
                color: '#f59e0b', system_functions: ['is_open'] },
        context: context
      )

      expect(result).to be_success
      expect(payload(result)).to include('created' => true)
      expect(payload(result).dig('option', 'value')).to eq('waiting')
      expect(values).to include('waiting')
      expect(context.authorization).to be_authorized
    end

    it 'reports an invalid system function as a coded refusal' do
      result = described_class.execute(
        args: { project_id: project_a.id, value: 'waiting', system_functions: ['nope'] },
        context: context
      )

      expect(result).not_to be_success
      expect(result.error_code).to eq(:refused)
      expect(result.reason).to eq(:invalid_system_function)
      expect(values).not_to include('waiting')
    end

    it 'runs over every project the token reaches and answers per project' do
      result = described_class.execute(
        args: { value: 'waiting', system_functions: ['is_open'], apply_to_all_projects: true },
        context: context
      )

      expect(result).to be_success
      body = payload(result)
      expect(body['total']).to eq(2)
      expect(body['succeeded']).to eq(1)
      expect(body['failed']).to eq(1)

      rows = body['results'].index_by { |row| row['project_id'] }
      expect(rows.fetch(project_a.id)).to include('status' => 'ok', 'created' => true)
      expect(rows.fetch(project_b.id)).to include('status' => 'refused', 'code' => 'no_status_field')
      expect(values).to include('waiting')
    end

    it 'refuses a token without the R9 grant before writing' do
      ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)

      result = described_class.execute(
        args: { project_id: project_a.id, value: 'waiting' }, context: tool_context(ungranted)
      )

      expect(result).not_to be_success
      expect(result.error_code).to eq(:forbidden)
      expect(values).not_to include('waiting')
    end

    it 'refuses a read-only token even with a grant row' do
      read_only = create_plus_token(user: user, organisation: organisation)
      LalabasePlus::Permissions.grant_admin!(read_only)

      result = described_class.execute(
        args: { project_id: project_a.id, value: 'waiting' }, context: tool_context(read_only)
      )

      expect(result).not_to be_success
      expect(result.error_code).to eq(:forbidden)
    end

    it 'answers a project outside the token reach like a missing one' do
      other_org = create(:organisation)
      foreign_project = create_plus_project(organisation: other_org)

      result = described_class.execute(
        args: { project_id: foreign_project.id, value: 'waiting' }, context: context
      )

      expect(result.kind).to eq(:empty)
    end
  end

  describe LalabasePlus::Tools::MergeStatusOption do
    before do
      LalabasePlus::Tools::UpsertStatusOption.execute(
        args: { project_id: project_a.id, value: 'waiting', system_functions: ['is_open'] },
        context: context
      )
    end

    it 'moves the tickets and removes the option' do
      ticket = create_ticket('waiting')

      result = described_class.execute(
        args: { project_id: project_a.id, from: 'waiting', into: 'in_progress' }, context: context
      )

      expect(result).to be_success
      expect(payload(result)).to include('updated_count' => 1, 'removed' => 'waiting', 'into' => 'in_progress')
      expect(ticket.reload.get_custom_attribute('status')).to eq('in_progress')
      expect(values).not_to include('waiting')
    end

    it 'is an admin, mutating tool' do
      expect(described_class.admin?).to be(true)
      expect(described_class.mutating?).to be(true)
    end
  end
end
