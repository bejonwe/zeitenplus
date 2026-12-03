# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe 'R2 project writes through /api/plus/v1', type: :request do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation, admin: true) }
  let(:write_token) { create_plus_token(user: user, organisation: organisation, read_only: false) }
  let(:headers) { plus_auth_headers(write_token) }

  before { LalabasePlus::Permissions.grant_admin!(write_token) }

  def project_path(org = organisation)
    "/api/plus/v1/organisations/#{org.id}/projects"
  end

  def create_project(token: write_token, org: organisation, **project)
    post project_path(org), params: { project: project }, as: :json,
                            headers: plus_auth_headers(token)
  end

  def update_project(project, token: write_token, **attributes)
    patch "/api/plus/v1/projects/#{project.id}", params: { project: attributes }, as: :json,
                                                 headers: plus_auth_headers(token)
  end

  def project_in(org, **attributes)
    ActsAsTenant.with_tenant(org) { create(:project, organisation: org, **attributes) }
  end

  def definition_fingerprint(project)
    ActsAsTenant.with_tenant(project.organisation) do
      project.ticket_attribute_definitions.order(:position).map do |definition|
        definition.attributes.except('id', 'project_id', 'created_at', 'updated_at')
      end
    end
  end

  def smart_folder_fingerprint(project)
    ActsAsTenant.with_tenant(project.organisation) do
      project.smart_folders.order(:name).map do |folder|
        {
          attributes: folder.attributes.except('id', 'project_id', 'organisation_id', 'created_at', 'updated_at'),
          groups: folder.smart_folder_rule_groups.order(:position).map do |group|
            [group.position,
             group.smart_folder_rules.order(:position).map do |rule|
               rule.attributes.except('id', 'smart_folder_rule_group_id', 'created_at', 'updated_at')
             end]
          end
        }
      end
    end
  end

  describe 'POST create' do
    it 'answers 201 with the row GET /api/v1/projects returns' do
      create_project(name: 'Nordlicht', description: 'Website')

      expect(response).to have_http_status(:created)
      created_body = json_body
      project = ActsAsTenant.with_tenant(organisation) { Project.find_by!(name: 'Nordlicht') }

      get "/api/v1/projects?organisation_id=#{organisation.id}", headers: headers
      core_row = response.parsed_body['data'].find { |row| row['id'] == project.id }

      expect(created_body['data']).to eq(core_row)
      expect(created_body.dig('data', 'organisation', 'name')).to eq(organisation.name)
    end

    it 'creates the same attribute definitions and smart folders as the web form' do
      # Two complete creates in one example are not an N+1: the same query shape
      # appears once per request, and Prosopite counts them together.
      Prosopite.pause do
        sign_in user

        post organisation_projects_path(organisation),
             params: { project: { name: 'Web', description: 'From the form' },
                       create_default_attributes: '1' }
        expect(response).to have_http_status(:redirect)

        create_project(name: 'API', description: 'From the API')
        expect(response).to have_http_status(:created)

        web_project, api_project = ActsAsTenant.with_tenant(organisation) do
          [Project.find_by!(name: 'Web'), Project.find_by!(name: 'API')]
        end

        expect(definition_fingerprint(api_project)).to eq(definition_fingerprint(web_project))
        expect(smart_folder_fingerprint(api_project)).to eq(smart_folder_fingerprint(web_project))
      end
    end

    it 'skips the defaults when create_default_attributes is false' do
      create_project(name: 'Ohne', create_default_attributes: false)

      expect(response).to have_http_status(:created)
      ActsAsTenant.with_tenant(organisation) do
        project = Project.find_by!(name: 'Ohne')
        expect(project.ticket_attribute_definitions).to be_empty
        expect(project.smart_folders).to be_empty
      end
    end

    it 'refuses a duplicate name as name_taken, without the model text' do
      project_in(organisation, name: 'Nordlicht')

      expect { create_project(name: 'Nordlicht') }
        .not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['error']).to eq('name_taken')
      expect(json_body['code']).to eq('refused')
      expect(json_body['reason']).to eq('name_taken')
      expect(json_body['errors']).to eq([I18n.t('lalabase_plus.projects.name_taken')])
    end

    it 'refuses a blank name as name_invalid' do
      create_project(name: '')

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['error']).to eq('name_invalid')
      expect(json_body['reason']).to eq('name_invalid')
      expect(json_body['errors']).to eq([I18n.t('lalabase_plus.projects.name_invalid')])
    end

    it 'replays an idempotent create instead of writing twice' do
      replay_headers = headers.merge('Idempotency-Key' => 'project-create-1')
      params = { project: { name: 'Einmal' } }

      post project_path, params: params, as: :json, headers: replay_headers
      first = json_body['data']
      post project_path, params: params, as: :json, headers: replay_headers

      expect(response).to have_http_status(:created)
      expect(json_body['data']).to eq(first)
      expect(ActsAsTenant.with_tenant(organisation) { Project.where(name: 'Einmal').count }).to eq(1)
    end

    it 'names every refusal: read-only, no grant, project-scoped, foreign organisation, no policy' do
      read_only = create_plus_token(user: user, organisation: organisation)
      create_project(token: read_only, name: 'Read only')
      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('read_only')

      ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)
      expect { create_project(token: ungranted, name: 'No grant') }
        .not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })
      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('admin_required')

      scoped_project = project_in(organisation)
      scoped = create_plus_project_token(user: user, organisation: organisation, projects: [scoped_project])
      LalabasePlus::Permissions.grant_admin!(scoped)
      expect { create_project(token: scoped, name: 'Scoped') }
        .not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })
      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('project_scoped')

      other_organisation = create(:organisation)
      create_project(org: other_organisation, name: 'Foreign')
      expect(response).to have_http_status(:not_found)
      expect(json_body['code']).to eq('not_found')

      plain_member = create_plus_actor(organisation: organisation)
      plain_token = create_plus_token(user: plain_member, organisation: organisation, read_only: false)
      LalabasePlus::Permissions.grant_admin!(plain_token)
      expect { create_project(token: plain_token, name: 'No policy') }
        .not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })
      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('forbidden')
    end
  end

  describe 'PATCH update' do
    let(:project) { project_in(organisation, name: 'Alt', description: 'Vorher') }

    it 'changes name and description and answers the core project shape' do
      update_project(project, name: 'Neu', description: 'Nachher')

      expect(response).to have_http_status(:ok)
      expect(json_body.dig('data', 'name')).to eq('Neu')
      expect(json_body.dig('data', 'description')).to eq('Nachher')
      expect(project.reload.name).to eq('Neu')
    end

    it 'refuses a duplicate name as name_taken and a blank name as name_invalid' do
      project_in(organisation, name: 'Belegt')

      update_project(project, name: 'Belegt')
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['error']).to eq('name_taken')

      update_project(project, name: '')
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_body['error']).to eq('name_invalid')
      expect(project.reload.name).to eq('Alt')
    end

    it 'answers 404 for a project outside the token reach and 403 without the grant' do
      foreign = project_in(create(:organisation))

      update_project(foreign, name: 'Neu')
      expect(response).to have_http_status(:not_found)

      ungranted = create_plus_token(user: user, organisation: organisation, read_only: false)
      update_project(project, token: ungranted, name: 'Neu')
      expect(response).to have_http_status(:forbidden)
      expect(json_body['code']).to eq('admin_required')
      expect(project.reload.name).to eq('Alt')
    end
  end
end
