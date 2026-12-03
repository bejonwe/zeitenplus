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
    pat = build(:personal_access_token, user: user, organisations: [organisation], read_only: read_only,
                                        project_scopes: projects ? { organisation => projects } : {})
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
  config.include PlusApiHelpers
end
