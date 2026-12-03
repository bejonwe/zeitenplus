# frozen_string_literal: true

require_relative '../../engine_helper'

RSpec.describe LalabasePlus::Actors::CreateProject do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_actor(organisation: organisation, admin: true) }

  def create_project(**attributes)
    described_class.call(organisation: organisation, current_user: user,
                         name: 'Nordlicht', **attributes)
  end

  it 'creates the project, its default attributes and its default smart folders' do
    result = nil

    expect { result = create_project(description: 'Website') }
      .to change { ActsAsTenant.with_tenant(organisation) { Project.count } }.by(1)

    expect(result).to be_success
    project = result.resource
    expect(project.name).to eq('Nordlicht')
    expect(project.description).to eq('Website')

    ActsAsTenant.with_tenant(organisation) do
      expect(project.ticket_attribute_definitions.pluck(:name))
        .to contain_exactly('status', 'priority', 'due_date')
      expect(project.smart_folders.count).to eq(5)
      expect(project.smart_folders.find_by(user: user, is_public: false).name)
        .to eq(I18n.t('services.default_smart_folder.my_tasks'))
    end
  end

  it 'skips both default services when asked to' do
    result = create_project(create_default_attributes: false)

    expect(result).to be_success
    ActsAsTenant.with_tenant(organisation) do
      expect(result.resource.ticket_attribute_definitions).to be_empty
      expect(result.resource.smart_folders).to be_empty
    end
  end

  it 'refuses a name already used in the organisation as :name_taken' do
    ActsAsTenant.with_tenant(organisation) { create(:project, organisation: organisation, name: 'Nordlicht') }

    result = nil
    expect { result = create_project }
      .not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })

    expect(result).not_to be_success
    expect(result.code).to eq(:name_taken)
    expect(result.errors).to eq([I18n.t('lalabase_plus.projects.name_taken')])
  end

  it 'refuses a blank name as :name_invalid, never with a model message' do
    result = create_project(name: '')

    expect(result).not_to be_success
    expect(result.code).to eq(:name_invalid)
    expect(result.errors).to eq([I18n.t('lalabase_plus.projects.name_invalid')])
  end

  it 'rolls the project back when the default services fail' do
    invalid = ActsAsTenant.with_tenant(organisation) { Project.new }
    allow(Projects::DefaultAttributeService).to receive(:new)
      .and_raise(ActiveRecord::RecordInvalid.new(invalid))

    expect { create_project }.not_to(change { ActsAsTenant.with_tenant(organisation) { Project.count } })
  end
end
