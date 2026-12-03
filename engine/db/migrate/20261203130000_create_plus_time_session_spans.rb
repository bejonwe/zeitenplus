# frozen_string_literal: true

# R1 sidecar: the optional start and end time of a time entry, kept out of the
# core `time_sessions` table (Tier C forbids new columns there).
#
# The time entry is the primary key: one span per entry, and no row of its own
# to keep in sync. `time` without a zone is deliberate (R1 §2): a span is a
# wall-clock range of the booking DAY in `occurred_on`, not an instant, so a
# timezone or DST change cannot move it to another day.
#
# The foreign key cascades: a hard-deleted entry takes its span with it. A soft
# delete (`deleted_at`) is an UPDATE and therefore leaves the span in place, so
# a restore brings it back unchanged.
class CreatePlusTimeSessionSpans < ActiveRecord::Migration[8.1]
  def change
    create_table :plus_time_session_spans, id: false do |t|
      t.uuid :time_session_id, null: false, primary_key: true
      t.time :start_time, null: false
      t.time :end_time, null: false
      t.timestamps
    end

    add_foreign_key :plus_time_session_spans, :time_sessions,
                    column: :time_session_id, on_delete: :cascade
  end
end
