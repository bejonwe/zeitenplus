# frozen_string_literal: true

# Additive sidecar table for in-progress ("started work") time tracking sessions
# before the user knows the final duration or end time. Kept out of core
# `time_sessions` because core enforces `duration > 0` and engine migrations may
# not alter core tables.
class CreatePlusActiveTimeSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :plus_active_time_sessions, id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.uuid :organisation_id, null: false
      t.uuid :user_id, null: false
      t.uuid :project_id, null: false
      t.uuid :ticket_id
      t.uuid :meeting_id
      t.date :occurred_on, null: false
      t.time :start_time, null: false
      t.text :description
      t.text :tag_list

      t.timestamps
    end

    add_index :plus_active_time_sessions, %i[organisation_id user_id created_at],
              name: 'index_plus_active_time_sessions_on_org_user_created'
    add_index :plus_active_time_sessions, :ticket_id
    add_index :plus_active_time_sessions, :meeting_id

    add_foreign_key :plus_active_time_sessions, :organisations, on_delete: :cascade
    add_foreign_key :plus_active_time_sessions, :users, on_delete: :cascade
    add_foreign_key :plus_active_time_sessions, :projects, on_delete: :cascade
    add_foreign_key :plus_active_time_sessions, :tickets, on_delete: :nullify
    add_foreign_key :plus_active_time_sessions, :meetings, on_delete: :nullify

    add_check_constraint :plus_active_time_sessions,
                         'NOT (ticket_id IS NOT NULL AND meeting_id IS NOT NULL)',
                         name: 'plus_active_time_sessions_single_subject'
  end
end
