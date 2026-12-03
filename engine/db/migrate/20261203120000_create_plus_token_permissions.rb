# frozen_string_literal: true

# R9: the per-token permission for organisation admin writes (projects, status
# options, tag rename/merge/delete). A separate plus_ table, because adding a
# column to personal_access_tokens is a core edit (plus/UPSTREAM_SYNC.md).
class CreatePlusTokenPermissions < ActiveRecord::Migration[8.1]
  def change
    create_table :plus_token_permissions, id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.references :personal_access_token, null: false, type: :uuid, index: { unique: true },
                                           foreign_key: { on_delete: :cascade }
      t.boolean :admin_writes, null: false, default: false

      t.timestamps
    end
  end
end
