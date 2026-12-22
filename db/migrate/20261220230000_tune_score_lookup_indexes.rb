class TuneScoreLookupIndexes < ActiveRecord::Migration[8.1]
  def up
    # Keep reverse lookups, but never drive a listing from the common IS NULL case.
    remove_index :scores, :duplicate_of_id
    add_index :scores, :duplicate_of_id, where: "duplicate_of_id IS NOT NULL"

    add_index :scores, [:group_key, :is_group_representative], name: :index_scores_on_group_key_and_representative
    remove_index :scores, :group_key

    # Let SQLite collect bounded planner statistics before the first requests.
    execute "PRAGMA optimize(0x10012)"
  end

  def down
    add_index :scores, :group_key
    remove_index :scores, name: :index_scores_on_group_key_and_representative
    remove_index :scores, :duplicate_of_id
    add_index :scores, :duplicate_of_id
  end
end
