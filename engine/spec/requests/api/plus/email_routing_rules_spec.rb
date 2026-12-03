# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'email routing rules', type: :request do
  let(:organisation) { create(:organisation) }
  let(:project) { create_plus_project(organisation) }
  let(:admin) { create_plus_admin(organisation: organisation) }
  let(:member) { create_plus_actor(organisation: organisation) }
  let(:admin_token) { create_plus_token(user: admin, organisation: organisation, read_only: false) }
  let(:member_token) { create_plus_token(user: member, organisation: organisation, read_only: false) }
  let(:admin_headers) { plus_auth_headers(admin_token).merge('Content-Type' => 'application/json') }

  def path(suffix = nil)
    "/api/plus/v1/organisations/#{organisation.id}/email_routing_rules#{suffix}"
  end

  def create_rule(position:, project: self.project, sender: nil, subject: nil)
    ActsAsTenant.with_tenant(organisation) do
      LalabasePlus::EmailRoutingRule.create!(organisation: organisation, project: project,
                                             position: position, sender_pattern: sender,
                                             subject_pattern: subject)
    end
  end

  describe 'GET' do
    it 'lists the rules ordered by position' do
      later = create_rule(position: 20, sender: '@later.test$')
      earlier = create_rule(position: 10, sender: '@earlier.test$')

      get path, headers: plus_auth_headers(admin_token)

      expect(response).to have_http_status(:ok)
      expect(json_body['data'].map { |rule| rule['id'] }).to eq([earlier.id, later.id])
    end

    it 'answers 404 for an organisation outside the token reach' do
      other = create(:organisation)
      get "/api/plus/v1/organisations/#{other.id}/email_routing_rules", headers: plus_auth_headers(admin_token)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST' do
    before { LalabasePlus::Permissions.grant_admin!(admin_token) }

    it 'creates a rule' do
      expect do
        post path, params: { position: 1, sender_pattern: '@acme\.example$', project_id: project.id }.to_json,
                   headers: admin_headers
      end.to change { ActsAsTenant.with_tenant(organisation) { LalabasePlus::EmailRoutingRule.count } }.by(1)

      expect(response).to have_http_status(:created)
      expect(json_body.dig('data', 'project_id')).to eq(project.id)
    end

    it 'refuses an invalid pattern with a coded refusal' do
      post path, params: { sender_pattern: '[', project_id: project.id }.to_json, headers: admin_headers

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['code']).to eq('pattern_invalid')
    end

    it 'refuses a project outside the organisation' do
      other = create(:organisation)
      foreign_project = ActsAsTenant.with_tenant(other) { create_plus_project(other) }

      ActsAsTenant.with_tenant(organisation) do
        post path, params: { sender_pattern: '@x.test$', project_id: foreign_project.id }.to_json,
                   headers: admin_headers
      end

      expect(response).to have_http_status(:unprocessable_entity)
      expect(json_body['code']).to eq('project_outside_organisation')
    end

    it 'refuses a write token without the plus admin grant' do
      post path, params: { sender_pattern: '@x.test$', project_id: project.id }.to_json,
                 headers: plus_auth_headers(member_token).merge('Content-Type' => 'application/json')

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('admin_required')
    end

    it 'refuses a member who is not an account admin even with the grant' do
      LalabasePlus::Permissions.grant_admin!(member_token)

      post path, params: { sender_pattern: '@x.test$', project_id: project.id }.to_json,
                 headers: plus_auth_headers(member_token).merge('Content-Type' => 'application/json')

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('forbidden')
    end

    it 'refuses a read-only token' do
      read_only = create_plus_token(user: admin, organisation: organisation)
      post path, params: { sender_pattern: '@x.test$', project_id: project.id }.to_json,
                 headers: plus_auth_headers(read_only).merge('Content-Type' => 'application/json')

      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('read_only')
    end
  end

  describe 'PATCH and DELETE' do
    before { LalabasePlus::Permissions.grant_admin!(admin_token) }

    it 'updates a rule' do
      rule = create_rule(position: 1, sender: '@old.test$')

      patch path("/#{rule.id}"), params: { sender_pattern: '@new.test$' }.to_json, headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(json_body.dig('data', 'sender_pattern')).to eq('@new.test$')
    end

    it 'deletes a rule' do
      rule = create_rule(position: 1, sender: '@old.test$')

      expect do
        delete path("/#{rule.id}"), headers: plus_auth_headers(admin_token)
      end.to change { ActsAsTenant.with_tenant(organisation) { LalabasePlus::EmailRoutingRule.count } }.by(-1)

      expect(response).to have_http_status(:no_content)
    end
  end
end
