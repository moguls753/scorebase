class AddPartialIndexOnLanguageAndDeletedAtToScores < ActiveRecord::Migration[8.1]
  def change
    add_index :scores, [:language, :deleted_at], where: "language <> ''",
              name: "index_scores_on_language_and_deleted_at"
  end
end
