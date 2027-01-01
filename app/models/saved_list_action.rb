class SavedListAction < ApplicationRecord
  def self.increment_for(date, action)
    with_connection do |db|
      db.exec_update(<<~SQL, "SavedListAction Increment", [date, action])
        INSERT INTO saved_list_actions (date, action, total) VALUES (?, ?, 1)
        ON CONFLICT (date, action) DO UPDATE SET total = total + 1
      SQL
    end
  end
end
