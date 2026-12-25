class AddChristmasIndexToScores < ActiveRecord::Migration[8.1]
  def change
    add_index :scores, [:deleted_at, :views], order: { views: :desc },
              name: :index_scores_christmas_by_views, where: <<~SQL.squish
      deleted_at IS NULL
      AND (LOWER(tags) LIKE '%christmas%' OR LOWER(title) LIKE '%christmas%') IS TRUE
    SQL
  end
end
