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

  def create_plus_admin(organisation:)
    user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      role = Role.find_or_create_account_admin(organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    user
  end

  # acts_as_tenant requires a tenant for every tenant-scoped create, and a
  # factory that is evaluated as an ARGUMENT runs before the tenant block opens.
  # This helper keeps the tenant around the create itself.
  def create_plus_project(organisation)
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation) }
  end

  # Gives a member the ticket rights the web form checks. The project
  # permission is the area gate; the token's reach is a second, separate limit.
  def grant_ticket_access(user:, project:, access: :read_write)
    ActsAsTenant.with_tenant(project.organisation) do
      create(:project_permission, user: user, project: project, tickets_access: access)
    end
  end

  def create_plus_token(user:, organisation:, read_only: true, project_scopes: {})
    pat = build(:personal_access_token, user: user, organisations: [organisation], read_only: read_only,
                                        project_scopes: project_scopes)
    pat.token_hash = nil
    pat.token_prefix = nil
    pat.generate_token!
    pat
  end

  def plus_auth_headers(token)
    { 'Authorization' => "Bearer #{token.token}" }
  end

  def json_body
    JSON.parse(response.body)
  end

  # ENV is process state; a spec that needs a configured (or missing) webhook
  # must put it back.
  def with_env(values)
    previous = values.to_h { |key, _value| [key, ENV[key]] }
    values.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    yield
  ensure
    previous.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end
end

RSpec.configure do |config|
  config.include PlusApiHelpers, type: :request
  config.include PlusApiHelpers
end
