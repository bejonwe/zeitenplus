# frozen_string_literal: true

# Fixtures for the R3 status-option specs: an account admin, a project with a
# status select definition, and a token context for the MCP+ tools.
module PlusStatusOptionHelpers
  def create_plus_admin(organisation:)
    user = create(:user)
    ActsAsTenant.with_tenant(organisation) do
      role = create(:admin_role, organisation: organisation)
      create(:membership, user: user, organisation: organisation, role: role, active: true)
    end
    user
  end

  def default_status_options
    [
      { 'value' => 'new', 'labels' => { 'de' => 'Neu', 'en' => 'New' },
        'color' => '#3B82F6', 'system_functions' => ['is_new'] },
      { 'value' => 'in_progress', 'labels' => { 'de' => 'In Bearbeitung', 'en' => 'In Progress' },
        'color' => '#F59E0B', 'system_functions' => ['is_in_progress'] }
    ]
  end

  def create_status_definition(project, options: nil)
    ActsAsTenant.with_tenant(project.organisation) do
      create(:ticket_attribute_definition,
             project: project, name: 'status', field_type: 'select',
             labels: { 'de' => 'Status', 'en' => 'Status' },
             options: { 'allowed_values' => options || default_status_options },
             position: 1, system: true, validation_rules: { 'required' => true })
    end
  end

  # A project of the organisation, under its tenant: organisation as a keyword
  # or as the one positional argument, whichever a spec calls.
  def create_plus_project(organisation = nil, **attributes)
    organisation ||= attributes.delete(:organisation)
    ActsAsTenant.with_tenant(organisation) do
      create(:project, organisation: organisation, **attributes)
    end
  end

  def tool_context(token)
    Lalabase::Tools::Context.new(
      actor: token.user, organisation: nil, project: nil, chat: nil,
      authorization: Lalabase::Tools::AuthorizationRecorder.new,
      reach: token.reach, token: token
    )
  end
end

RSpec.configure do |config|
  config.include PlusStatusOptionHelpers
end
