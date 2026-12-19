class AddSearchTextFingerprintToScores < ActiveRecord::Migration[8.1]
  # Native ALTER preserves the six FTS triggers on scores.
  def up
    execute "ALTER TABLE scores ADD COLUMN search_text_fingerprint varchar"
  end

  def down
    execute "ALTER TABLE scores DROP COLUMN search_text_fingerprint"
  end
end
