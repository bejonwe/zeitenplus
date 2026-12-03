# frozen_string_literal: true

require_relative '../../../engine_helper'

RSpec.describe LalabasePlus::Actors::SaveTicketAttributeOption, type: :service do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_admin(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let!(:definition) { create_status_definition(project) }

  before { ActsAsTenant.current_tenant = organisation }
  after { ActsAsTenant.current_tenant = nil }

  def save(value:, **options)
    described_class.new(attribute_definition: definition, value: value, current_user: user, **options)
  end

  def values
    definition.reload.allowed_values.map { |option| option['value'] }
  end

  def option(value)
    definition.reload.allowed_values.find { |candidate| candidate['value'] == value }
  end

  it 'adds one option with its labels, colour and system functions' do
    actor = save(value: 'waiting', labels: { 'de' => 'Wartet', 'en' => 'Waiting' },
                 color: '#f59e0b', system_functions: ['is_open'])
    result = actor.call

    expect(result).to be_success
    expect(actor.created?).to be(true)
    expect(values).to include('waiting')
    expect(option('waiting')).to include(
      'value' => 'waiting',
      'labels' => { 'de' => 'Wartet', 'en' => 'Waiting' },
      'color' => '#f59e0b',
      'system_functions' => ['is_open']
    )
    expect(actor.option).to eq(option('waiting'))
  end

  it 'updates an existing option in place, keeping its position and level' do
    definition.update!(
      options: { 'allowed_values' => [
        { 'value' => 'low', 'labels' => { 'de' => 'Niedrig', 'en' => 'Low' }, 'level' => 1 },
        { 'value' => 'high', 'labels' => { 'de' => 'Hoch', 'en' => 'High' }, 'level' => 2 }
      ] }
    )

    result = save(value: 'high', label: 'Sehr hoch', color: '#EF4444').call

    expect(result).to be_success
    expect(values).to eq(%w[low high])
    expect(option('high')['labels']).to eq('de' => 'Sehr hoch', 'en' => 'Sehr hoch')
    expect(option('high')['level']).to eq(2)
    expect(option('high')['color']).to eq('#EF4444')
  end

  it 'is idempotent: saving the same value twice leaves one option' do
    save(value: 'waiting', system_functions: ['is_open']).call
    actor = save(value: 'waiting', system_functions: ['is_open'])
    result = actor.call

    expect(result).to be_success
    expect(actor.created?).to be(false)
    expect(values.count('waiting')).to eq(1)
  end

  it 'refuses a system function outside the registry' do
    result = save(value: 'waiting', system_functions: ['not_a_function']).call

    expect(result).not_to be_success
    expect(result.code).to eq(:invalid_system_function)
    expect(values).not_to include('waiting')
  end

  it 'refuses a colour that is not a hex value' do
    result = save(value: 'waiting', color: 'orange').call

    expect(result).not_to be_success
    expect(result.code).to eq(:invalid_color)
    expect(values).not_to include('waiting')
  end

  it 'refuses a blank value' do
    result = save(value: '  ').call

    expect(result).not_to be_success
    expect(result.code).to eq(:value_invalid)
  end

  it 'refuses a value another option already uses (case-insensitively)' do
    result = save(value: 'In_Progress').call

    expect(result).not_to be_success
    expect(result.code).to eq(:value_invalid)
  end

  it 'renames an unused option value' do
    save(value: 'waiting').call

    result = save(value: 'waiting_for_customer', previous_value: 'waiting').call

    expect(result).to be_success
    expect(values).to include('waiting_for_customer')
    expect(values).not_to include('waiting')
  end

  it 'refuses to rename a value a ticket still carries' do
    save(value: 'waiting').call
    create(:ticket, project: project, organisation: organisation, creator: user,
                    custom_attributes: { 'status' => 'waiting' })

    result = save(value: 'waiting_for_customer', previous_value: 'waiting').call

    expect(result).not_to be_success
    expect(result.code).to eq(:option_in_use)
    expect(values).to include('waiting')
    expect(values).not_to include('waiting_for_customer')
  end
end
