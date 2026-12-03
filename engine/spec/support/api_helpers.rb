# frozen_string_literal: true

# Shared setup for the engine's request specs: an organisation with an acting
# member and a personal access token that reaches it.
module PlusApiHelpers
  def create_plus_actor(organisation: create(:organisation), admin: false)
    user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      role = admin ? create(:admin_role, organisation: organisation) : create(:role, organisation: organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    user
  end

  # A token whose reach is limited to the given projects of the organisation.
  def create_plus_project_token(user:, organisation:, projects:, read_only: false)
    create_plus_token(user: user, organisation: organisation, read_only: read_only, projects: projects)
  end

  # An account admin of the organisation, with the membership the core writes.
  def create_plus_admin(organisation:)
    user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      role = Role.find_or_create_account_admin(organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    user
  end

  # Gives a member the ticket rights the web form checks. The project
  # permission is the area gate; the token's reach is a second, separate limit.
  # Idempotent: a time-rights fixture already creates the ProjectPermission, so
  # this updates that row instead of failing on its uniqueness.
  def grant_ticket_access(user:, project:, access: :read_write)
    ActsAsTenant.with_tenant(project.organisation) do
      permission = ProjectPermission.find_or_initialize_by(project: project, user: user)
      permission.tickets_access = access
      permission.deleted_at = nil
      permission.skip_auto_subscribe = true
      permission.save!
    end
  end

  def create_plus_token(user:, organisation:, read_only: true, project_scopes: {}, projects: nil)
    scopes = projects ? { organisation => projects } : project_scopes
    pat = build(:personal_access_token, user: user, organisations: [organisation], read_only: read_only,
                                        project_scopes: scopes)
    pat.token_hash = nil
    pat.token_prefix = nil
    pat.generate_token!
    pat
  end

  # Turns the acting member into an account admin of the organisation. TagPolicy
  # (and the other admin policies) require that on top of the R9 token grant.
  def make_plus_admin(user:, organisation:)
    ActsAsTenant.with_tenant(organisation) do
      role = create(:admin_role, organisation: organisation)
      Membership.find_by!(user: user, organisation: organisation).update!(role: role)
    end
    user
  end

  def plus_auth_headers(token)
    { 'Authorization' => "Bearer #{token.token}" }
  end

  # A project of `organisation`, built under its tenant. Takes the organisation
  # as a keyword (S4/S10) or as the one positional argument (S12).
  def create_plus_project(organisation = nil, **attributes)
    organisation ||= attributes.delete(:organisation)
    ActsAsTenant.with_tenant(organisation) do
      create(:project, organisation: organisation, **attributes)
    end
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
  # Not only request specs: actor and service specs build the same acting member.
  config.include PlusApiHelpers
end
