class CreateSavedScoreStats < ActiveRecord::Migration[8.1]
  def change
    # No sequential IDs to reveal insertion order or line up with visit markers.
    create_table :saved_score_adds, primary_key: [:date, :score_id], options: "WITHOUT ROWID" do |t|
      t.date :date, null: false
      t.integer :score_id, null: false
      t.integer :total, null: false
    end

    create_table :saved_list_actions, primary_key: [:date, :action], options: "WITHOUT ROWID" do |t|
      t.date :date, null: false
      t.string :action, null: false
      t.integer :total, null: false
    end

    create_table :saved_score_visits, primary_key: [:visit_id], options: "WITHOUT ROWID" do |t|
      t.references :visit, null: false, index: false, foreign_key: { to_table: :ahoy_visits, on_delete: :cascade }
      t.date :date, null: false, index: true
    end
  end
end
