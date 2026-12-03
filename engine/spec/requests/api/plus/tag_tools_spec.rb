# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'MCP+ tag tools', type: :request do
  let(:organisation) { create(:organisation) }
  let(:other_organisation) { create(:organisation) }

  let(:user) do
    member = create_plus_actor(organisation: organisation)
    make_plus_admin(user: member, organisation: organisation)
  end

  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:read_only_token) { create_plus_token(user: user, organisation: organisation, read_only: true) }

  let(:project) { ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) } }
  let(:ticket) do
    ActsAsTenant.with_tenant(organisation) do
      create(:ticket, project: project, organisation: organisation, creator: user)
    end
  end

  let!(:tag) do
    ActsAsTenant.with_tenant(organisation) do
      created = create(:tag, organisation: organisation, name: 'kst acme')
      create(:tagging, tag: created, taggable: ticket)
      created
    end
  end

  after { ActsAsTenant.current_tenant = nil }

  def rpc(method, params, token: write_token)
    post '/api/plus/mcp',
         params: { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json,
         headers: plus_auth_headers(token).merge('Content-Type' => 'application/json')
    json_body
  end

  def tool_names(token: write_token)
    rpc('tools/list', {}, token: token).dig('result', 'tools').map { |tool| tool['name'] }
  end

  def call_tool(name, arguments, token: write_token)
    rpc('tools/call', { name: name, arguments: arguments }, token: token)['result']
  end

  def payload(result)
    expect(result['isError']).to be_falsey, "expected a successful tool answer, got #{result.inspect}"
    JSON.parse(result.dig('content', 0, 'text'))
  end

  def in_org(&block)
    ActsAsTenant.with_tenant(organisation, &block)
  end

  describe 'tools/list' do
    it 'hides the admin tools without the R9 grant, lists them with it, and hides them after a revoke' do
      expect(tool_names).to include('list_tags')
      expect(tool_names & %w[rename_tag merge_tags delete_tag]).to be_empty

      LalabasePlus::Permissions.grant_admin!(write_token)
      expect(tool_names).to include('list_tags', 'rename_tag', 'merge_tags', 'delete_tag')

      LalabasePlus::Permissions.revoke_admin!(write_token)
      expect(tool_names & %w[rename_tag merge_tags delete_tag]).to be_empty
    end

    it 'offers list_tags to a read-only token but no tag write' do
      names = tool_names(token: read_only_token)

      expect(names).to include('list_tags')
      expect(names & %w[rename_tag merge_tags delete_tag]).to be_empty
    end
  end

  describe 'list_tags' do
    it 'answers the REST rows for an organisation in reach' do
      result = call_tool('list_tags', { organisation_id: organisation.id })
      rows = payload(result)['data']

      expect(rows.map { |row| row['name'] }).to eq(['kst acme'])
      expect(rows.first.dig('usage', 'tickets')).to eq(1)
    end

    it 'answers not_found for another organisation' do
      result = call_tool('list_tags', { organisation_id: other_organisation.id })

      expect(result['isError']).to be(true)
      expect(result.dig('_meta', 'lalabase/code')).to eq('not_found')
    end
  end

  describe 'admin tools' do
    it 'is not registered for a token without the R9 grant' do
      result = call_tool('rename_tag', { organisation_id: organisation.id, tag_id: tag.id, name: 'neu' })

      expect(result).to be_nil
      expect(json_body.dig('error', 'message')).to be_present
      expect(tag.reload.name).to eq('kst acme')
    end

    it 'refuses a direct call without the R9 grant in the tool body too' do
      context = ::Lalabase::Tools::Context.new(actor: user, reach: write_token.reach, token: write_token)

      result = LalabasePlus::Tools::RenameTag.execute(
        args: { organisation_id: organisation.id, tag_id: tag.id, name: 'neu' }, context: context
      )

      expect(result.success?).to be(false)
      expect(result.error_code).to eq(:forbidden)
      expect(tag.reload.name).to eq('kst acme')
    end

    context 'with the R9 grant' do
      before { LalabasePlus::Permissions.grant_admin!(write_token) }

      it 'renames a tag' do
        result = call_tool('rename_tag',
                           { organisation_id: organisation.id, tag_id: tag.id, name: 'Neu' })

        expect(payload(result).dig('data', 'name')).to eq('neu')
        expect(tag.reload.name).to eq('neu')
      end

      it 'merges two tags without duplicate taggings' do
        source = in_org { create(:tag, organisation: organisation, name: 'kunde a') }
        target = in_org { create(:tag, organisation: organisation, name: 'kunde-a') }
        in_org do
          create(:tagging, tag: source, taggable: ticket)
          create(:tagging, tag: target, taggable: ticket)
        end

        result = call_tool('merge_tags',
                           { organisation_id: organisation.id, tag_id: source.id, into: target.id })
        data = payload(result)['data']

        expect(data['duplicates']).to eq(1)
        in_org { expect(Tag.where(id: source.id)).to be_empty }
        expect(ticket.reload.taggings.where(tag_id: target.id).count).to eq(1)
      end

      it 'refuses delete_tag without confirm: true' do
        result = call_tool('delete_tag',
                           { organisation_id: organisation.id, tag_id: tag.id, confirm: false })

        expect(result['isError']).to be(true)
        expect(result.dig('_meta', 'lalabase/reason')).to eq('confirmation_required')
        in_org { expect(Tag.where(id: tag.id)).to exist }
      end

      it 'deletes a tag and answers the affected counts with confirm: true' do
        result = call_tool('delete_tag',
                           { organisation_id: organisation.id, tag_id: tag.id, confirm: true })
        data = payload(result)['data']

        expect(data).to include('deleted' => true, 'name' => 'kst acme')
        expect(data.dig('affected', 'tickets')).to eq(1)
        in_org { expect(Tag.where(id: tag.id)).to be_empty }
        expect(Tagging.where(tag_id: tag.id)).to be_empty
      end
    end
  end
end
