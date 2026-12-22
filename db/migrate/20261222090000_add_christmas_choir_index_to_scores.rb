class AddChristmasChoirIndexToScores < ActiveRecord::Migration[8.1]
  def change
    # Lead with deleted_at so the count can seek this index just like the
    # listing, even without an ORDER BY views.
    add_index :scores, [:deleted_at, :views], name: :index_scores_christmas_choir_by_views, where: <<~SQL.squish
      deleted_at IS NULL
      AND (LOWER(tags) LIKE '%christmas%' OR LOWER(title) LIKE '%christmas%')
      AND (instruments LIKE '%SATB%' OR voicing LIKE '%SATB%')
    SQL
  end
end
