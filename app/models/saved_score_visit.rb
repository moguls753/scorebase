class SavedScoreVisit < ApplicationRecord
  belongs_to :visit, class_name: "Ahoy::Visit"

  def self.mark(date, visit_id)
    # A delayed save can arrive just across UTC midnight. Keep only the first day.
    with_connection do |db|
      db.exec_update(<<~SQL, "SavedScoreVisit Mark", [date, visit_id])
        INSERT INTO saved_score_visits (date, visit_id) VALUES (?, ?)
        ON CONFLICT (visit_id) DO UPDATE SET date = excluded.date WHERE excluded.date < date
      SQL
    end
  end
end
