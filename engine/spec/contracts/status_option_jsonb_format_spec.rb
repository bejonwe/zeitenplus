# frozen_string_literal: true

require_relative '../engine_helper'

# The jsonb option shape the core reads (R3). If upstream changes the structure
# of TicketAttributeDefinition#allowed_values, this fails on the next sync
# instead of the plus endpoints silently writing options nothing displays.
RSpec.describe 'status option jsonb format contract' do
  let(:organisation) { create(:organisation) }
  let(:user) { create_plus_admin(organisation: organisation) }
  let(:project) { create_plus_project(organisation: organisation) }
  let!(:definition) { create_status_definition(project) }

  before { ActsAsTenant.current_tenant = organisation }
  after { ActsAsTenant.current_tenant = nil }

  def save(value, **options)
    LalabasePlus::Actors::SaveTicketAttributeOption.call(
      attribute_definition: definition, value: value, current_user: user, **options
    )
  end

  it 'writes exactly value, labels, color and system_functions for a new option' do
    save('waiting', labels: { 'de' => 'Wartet', 'en' => 'Waiting' },
                    color: '#F59E0B', system_functions: ['is_open'])

    stored = definition.reload.options['allowed_values'].find { |option| option['value'] == 'waiting' }

    expect(stored.keys).to contain_exactly('value', 'labels', 'color', 'system_functions')
    expect(stored['value']).to eq('waiting')
    expect(stored['labels']).to eq('de' => 'Wartet', 'en' => 'Waiting')
    expect(stored['color']).to match(TicketAttributeDefinition::OPTION_COLOR_FORMAT)
    expect(stored['system_functions']).to eq(['is_open'])

    # The readers the ticket screens and the API use all see it.
    expect(definition.allowed_values).to include(stored)
    expect(definition.system_functions_for('waiting')).to eq(['is_open'])
    expect(definition.display_value('waiting', :de)).to eq('Wartet')
  end

  it 'keeps the extra level key of an existing option when another field changes' do
    definition.update!(
      options: { 'allowed_values' => [
        { 'value' => 'low', 'labels' => { 'de' => 'Niedrig', 'en' => 'Low' },
          'color' => '#93C5FD', 'level' => 1 },
        { 'value' => 'high', 'labels' => { 'de' => 'Hoch', 'en' => 'High' },
          'color' => '#F97316', 'level' => 2 }
      ] }
    )

    save('high', color: '#EF4444')

    stored = definition.reload.options['allowed_values'].find { |option| option['value'] == 'high' }

    expect(stored.keys).to contain_exactly('value', 'labels', 'color', 'level')
    expect(stored['level']).to eq(2)
    expect(stored['color']).to eq('#EF4444')
  end
end
