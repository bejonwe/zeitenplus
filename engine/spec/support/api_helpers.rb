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

  def create_plus_token(user:, organisation:, read_only: true)
    pat = build(:personal_access_token, user: user, organisations: [organisation], read_only: read_only)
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

  def json_body
    JSON.parse(response.body)
  end
end

RSpec.configure do |config|
  config.include PlusApiHelpers, type: :request
end
