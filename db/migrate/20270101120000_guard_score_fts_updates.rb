class GuardScoreFtsUpdates < ActiveRecord::Migration[8.1]
  # UPDATE OF matches the spelling in SET, even for SQLite's aliases of id.
  def up
    replace_search_trigger(<<-SQL.strip)
      AFTER UPDATE OF id, rowid, _rowid_, oid, deleted_at,
                      title_search_normalized, composer_search_normalized, genre ON scores
      WHEN (OLD.deleted_at IS NULL OR NEW.deleted_at IS NULL)
        AND (OLD.id IS NOT NEW.id
          OR OLD.deleted_at IS NOT NEW.deleted_at
          OR COALESCE(LOWER(OLD.title_search_normalized), '') IS NOT COALESCE(LOWER(NEW.title_search_normalized), '')
          OR COALESCE(LOWER(OLD.composer_search_normalized), '') IS NOT COALESCE(LOWER(NEW.composer_search_normalized), '')
          OR COALESCE(LOWER(OLD.genre), '') IS NOT COALESCE(LOWER(NEW.genre), ''))
    SQL

    replace_instruments_trigger(<<-SQL.strip)
      AFTER UPDATE OF id, rowid, _rowid_, oid, deleted_at, instruments ON scores
      WHEN ((OLD.deleted_at IS NULL AND OLD.instruments != '')
         OR (NEW.deleted_at IS NULL AND NEW.instruments != ''))
        AND (OLD.id IS NOT NEW.id
          OR OLD.deleted_at IS NOT NEW.deleted_at
          OR LOWER(OLD.instruments) IS NOT LOWER(NEW.instruments))
    SQL
  end

  def down
    replace_search_trigger("AFTER UPDATE ON scores")
    replace_instruments_trigger("AFTER UPDATE ON scores")
  end

  private

  def replace_search_trigger(event)
    execute "DROP TRIGGER scores_search_fts_au"
    execute <<-SQL
      CREATE TRIGGER scores_search_fts_au #{event}
      BEGIN
        INSERT INTO scores_search_fts(scores_search_fts, rowid, title, composer, genre)
        SELECT 'delete', OLD.id,
               COALESCE(LOWER(OLD.title_search_normalized), ''),
               COALESCE(LOWER(OLD.composer_search_normalized), ''),
               COALESCE(LOWER(OLD.genre), '')
        WHERE OLD.deleted_at IS NULL;

        INSERT INTO scores_search_fts(rowid, title, composer, genre)
        SELECT NEW.id,
               COALESCE(LOWER(NEW.title_search_normalized), ''),
               COALESCE(LOWER(NEW.composer_search_normalized), ''),
               COALESCE(LOWER(NEW.genre), '')
        WHERE NEW.deleted_at IS NULL;
      END;
    SQL
  end

  def replace_instruments_trigger(event)
    execute "DROP TRIGGER scores_instruments_fts_au"
    execute <<-SQL
      CREATE TRIGGER scores_instruments_fts_au #{event}
      BEGIN
        INSERT INTO scores_instruments_fts(scores_instruments_fts, rowid, instruments)
        SELECT 'delete', OLD.id, LOWER(OLD.instruments)
        WHERE OLD.instruments IS NOT NULL
          AND OLD.instruments != ''
          AND OLD.deleted_at IS NULL;

        INSERT INTO scores_instruments_fts(rowid, instruments)
        SELECT NEW.id, LOWER(NEW.instruments)
        WHERE NEW.instruments IS NOT NULL
          AND NEW.instruments != ''
          AND NEW.deleted_at IS NULL;
      END;
    SQL
  end
end
