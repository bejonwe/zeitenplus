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
    create_plus_token(user: user, organisation: organisation, read_only: read_only,
                      project_scopes: { organisation => projects })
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
end

RSpec.configure do |config|
  # Not only request specs: the actor specs build the same acting member.
  config.include PlusApiHelpers
end
