class SavedScoreAdd < ApplicationRecord
  def self.increment_for(date, score_id)
    # upsert_all inlines values into traces. A named bind also uses the saved_ids log filter.
    id = ActiveRecord::Relation::QueryAttribute.new("saved_ids", score_id, type_for_attribute("score_id"))
    with_connection do |db|
      db.exec_update(<<~SQL, "SavedScoreAdd Increment", [date, id])
        INSERT INTO saved_score_adds (date, score_id, total) VALUES (?, ?, 1)
        ON CONFLICT (date, score_id) DO UPDATE SET total = total + 1
      SQL
    end
  end
end
