# frozen_string_literal: true

module Zeitenplus
  # Dedicated schema migrations table for the engine so Zeiten+ migration
  # versions can never collide with upstream timestamps in Rails' shared
  # `schema_migrations` table.
  class SchemaMigration < ActiveRecord::SchemaMigration
    TABLE_NAME = 'plus_schema_migrations'

    def table_name
      TABLE_NAME
    end
  end
end
