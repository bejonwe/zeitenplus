# frozen_string_literal: true

# Shared setup for the engine's request specs: an organisation with an acting
# member and a personal access token that reaches it.
module PlusApiHelpers
  def create_plus_actor(organisation: create(:organisation))
    user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      role = create(:role, organisation: organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    user
  end

  def create_plus_token(user:, organisation:, read_only: true, projects: nil)
    attributes = { user: user, organisations: [organisation], read_only: read_only }
    attributes[:project_scopes] = { organisation => projects } if projects
    pat = build(:personal_access_token, **attributes)
    pat.token_hash = nil
    pat.token_prefix = nil
    pat.generate_token!
    pat
  end

  def plus_auth_headers(token)
    { 'Authorization' => "Bearer #{token.token}" }
  end

  # A project of `organisation`, built under its tenant.
  def create_plus_project(organisation:, **attributes)
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, **attributes) }
  end

  # Time rights for `user` on `project`. The factory also grants the standing
  # ProjectPermission the time row counts on.
  def create_plus_time_permission(user:, project:, **attributes)
    ActsAsTenant.with_tenant(project.organisation) do
      create(:time_session_permission, user: user, project: project, **attributes)
    end
  end

  def create_plus_time_session(project:, creator:, **attributes)
    ActsAsTenant.with_tenant(project.organisation) do
      create(:time_session, project: project, organisation: project.organisation, creator: creator, **attributes)
    end
  end

  def create_plus_ticket(project:, creator:, **attributes)
    ActsAsTenant.with_tenant(project.organisation) do
      create(:ticket, project: project, organisation: project.organisation, creator: creator, **attributes)
    end
  end

  def json_body
    JSON.parse(response.body)
  end
end

RSpec.configure do |config|
  config.include PlusApiHelpers, type: :request
end
