# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'R2 project tools on MCP+', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation, admin: true) }
  let(:token) { create_plus_token(user: user, organisation: organisation, read_only: false) }

  before { LalabasePlus::Permissions.grant_admin!(token) }

  def headers(pat = token)
    plus_auth_headers(pat).merge('Content-Type' => 'application/json')
  end

  def rpc(method, params = {})
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def tool_names(pat = token)
    post '/api/plus/mcp', params: rpc('tools/list'), headers: headers(pat)
    json_body.dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(name, **arguments)
    pat = arguments.delete(:token) || token
    post '/api/plus/mcp',
         params: rpc('tools/call', { name: name, arguments: arguments }), headers: headers(pat)
    json_body['result']
  end

  def payload(result)
    JSON.parse(result.dig('content', 0, 'text'))
  end

  def code(result) = result.dig('_meta', 'lalabase/code')
  def reason(result) = result.dig('_meta', 'lalabase/reason')

  def project_in(org, **attributes)
    ActsAsTenant.with_tenant(org) { create(:project, organisation: org, **attributes) }
  end

  describe 'tools/list' do
    it 'hides both tools without the admin grant and lists them with it' do
      ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)

      expect(tool_names(ungranted)).not_to include('create_project', 'update_project')
      expect(tool_names).to include('create_project', 'update_project')
    end
  end

  describe 'create_project' do
    it 'creates a project with its defaults and answers the core project shape' do
      result = call_tool('create_project', organisation_id: organisation.id, name: 'Nordlicht',
                                           description: 'Website')

      expect(result['isError']).not_to be true
      data = payload(result)['data']
      project = ActsAsTenant.with_tenant(organisation) { Project.find_by!(name: 'Nordlicht') }

      expect(data['id']).to eq(project.id)
      expect(data['description']).to eq('Website')
      ActsAsTenant.with_tenant(organisation) do
        expect(project.ticket_attribute_definitions.pluck(:name))
          .to contain_exactly('status', 'priority', 'due_date')
        expect(project.smart_folders.count).to eq(5)
      end
    end

    it 'replays an idempotent call instead of creating twice' do
      first = call_tool('create_project', organisation_id: organisation.id, name: 'Einmal',
                                          idempotency_key: 'project-create-1')
      second = call_tool('create_project', organisation_id: organisation.id, name: 'Einmal',
                                           idempotency_key: 'project-create-1')

      expect(payload(second)).to eq(payload(first))
      expect(ActsAsTenant.with_tenant(organisation) { Project.where(name: 'Einmal').count }).to eq(1)
    end

    it 'names the refusals: foreign organisation, project-scoped token and a taken name' do
      foreign = create(:organisation)
      expect(code(call_tool('create_project', organisation_id: foreign.id, name: 'Fremd'))).to eq('not_found')

      scoped_project = project_in(organisation)
      scoped = create_plus_project_token(user: user, organisation: organisation, projects: [scoped_project])
      LalabasePlus::Permissions.grant_admin!(scoped)
      result = call_tool('create_project', token: scoped, organisation_id: organisation.id, name: 'Scoped')
      expect(code(result)).to eq('refused')
      expect(reason(result)).to eq('project_scoped')

      project_in(organisation, name: 'Belegt')
      result = call_tool('create_project', organisation_id: organisation.id, name: 'Belegt')
      expect(code(result)).to eq('refused')
      expect(reason(result)).to eq('name_taken')
    end

    it 'checks the admin grant itself, even past the listing' do
      ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)
      context = Lalabase::Tools::Context.new(
        actor: user, organisation: nil, project: nil, chat: nil,
        authorization: Lalabase::Tools::AuthorizationRecorder.new,
        reach: ungranted.reach, token: ungranted
      )

      result = LalabasePlus::Tools::CreateProject.execute(
        args: { organisation_id: organisation.id, name: 'Ohne Grant' }, context: context
      )

      expect(result.error_code).to eq(:forbidden)
      expect(result.reason).to eq(:admin_required)
      expect(ActsAsTenant.with_tenant(organisation) { Project.where(name: 'Ohne Grant') }).to be_empty
    end
  end

  describe 'update_project' do
    let(:project) { project_in(organisation, name: 'Alt', description: 'Vorher') }

    it 'changes the project and answers the core project shape' do
      result = call_tool('update_project', project_id: project.id, name: 'Neu', description: 'Nachher')

      expect(result['isError']).not_to be true
      expect(payload(result).dig('data', 'name')).to eq('Neu')
      expect(project.reload.name).to eq('Neu')
      expect(project.description).to eq('Nachher')
    end

    it 'answers not_found outside the token and refuses a taken name' do
      foreign = project_in(create(:organisation), name: 'Fremd')
      expect(code(call_tool('update_project', project_id: foreign.id, name: 'Neu'))).to eq('not_found')

      project_in(organisation, name: 'Belegt')
      result = call_tool('update_project', project_id: project.id, name: 'Belegt')
      expect(code(result)).to eq('refused')
      expect(reason(result)).to eq('name_taken')
      expect(project.reload.name).to eq('Alt')
    end

    it 'requires a change and rejects a malformed id as invalid input' do
      expect(code(call_tool('update_project', project_id: project.id))).to eq('invalid_input')
      expect(code(call_tool('update_project', project_id: 'oops', name: 'Neu'))).to eq('invalid_input')
    end
  end
end
