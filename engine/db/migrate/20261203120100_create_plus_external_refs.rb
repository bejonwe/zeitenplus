# frozen_string_literal: true

# R8 option A: an external identifier attached to a ticket or a comment, so the
# n8n pipeline can store an email Message-ID and find the record again on a
# re-delivered mail. A separate plus_ table, because a core column would be a
# core edit (plus/UPSTREAM_SYNC.md).
#
# The unique index is per organisation, kind and value: one Message-ID names
# exactly one record in an organisation, and a replay is a no-op.
class CreatePlusExternalRefs < ActiveRecord::Migration[8.1]
  def change
    create_table :plus_external_refs, id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.references :organisation, null: false, type: :uuid, index: true,
                                  foreign_key: { on_delete: :cascade }
      t.references :record, polymorphic: true, null: false, type: :uuid, index: true
      t.string :kind, null: false
      t.string :value, null: false

      t.timestamps
    end

    add_index :plus_external_refs, %i[organisation_id kind value], unique: true,
                                                                   name: 'index_plus_external_refs_on_org_kind_value'
  end
end
