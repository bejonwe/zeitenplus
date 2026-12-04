# frozen_string_literal: true

# R8 option A, matching step 3: sender/subject pattern -> project rules live in
# zeitenplus instead of an n8n data table, so the pipeline reads one API answer.
# A separate plus_ table, because a core column would be a core edit.
class CreatePlusEmailRoutingRules < ActiveRecord::Migration[8.1]
  def change
    create_table :plus_email_routing_rules, id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.references :organisation, null: false, type: :uuid, index: true,
                                  foreign_key: { on_delete: :cascade }
      t.integer :position, null: false, default: 0
      t.string :sender_pattern
      t.string :subject_pattern
      t.references :project, null: false, type: :uuid,
                             foreign_key: { on_delete: :cascade }

      t.timestamps
    end

    add_index :plus_email_routing_rules, %i[organisation_id position],
              name: 'index_plus_email_routing_rules_on_org_position'
  end
end
