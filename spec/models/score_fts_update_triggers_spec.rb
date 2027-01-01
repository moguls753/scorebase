require "rails_helper"

RSpec.describe "Score FTS update triggers" do
  let!(:score) { create(:score, :stretta, title: "Aria", composer: "Händel", instruments: "Oboe") }

  # Trigger statements run inside SQLite, below Active Record's SQL instrumentation.
  def fts_writes
    writes = []
    Score.with_connection do |db|
      db.raw_connection.trace { |sql| writes << sql[/\bINSERT INTO (scores_\w+_fts)\b/i, 1] }
      yield
    ensure
      db.raw_connection.trace
    end
    writes.compact.uniq
  end

  def search_ids(query)
    Score.connection.select_values(Arel.sql("SELECT rowid FROM scores_search_fts WHERE scores_search_fts MATCH ?", query))
  end

  def instrument_ids(query)
    Score.connection.select_values(Arel.sql("SELECT rowid FROM scores_instruments_fts WHERE instruments MATCH ?", query))
  end

  it "skips both indexes for views, grouping and upserts with unchanged index values" do
    row = score.slice(:source, :external_id, :title_search_normalized, :composer_search_normalized, :genre, :instruments)
    writes = fts_writes do
      score.increment!(:views)
      score.update_columns(group_key: "edition", is_group_representative: true)
      Score.upsert_all([row], unique_by: %i[source external_id])
      score.update_columns(title_search_normalized: "ARIA", genre: "", instruments: "oboe")
    end
    expect(writes).to be_empty
  end

  it "updates only search for changes to genre and the normalized columns" do
    expect(fts_writes { score.update_columns(genre: "Suite", instruments: "Oboe") }).to eq(["scores_search_fts"])
    expect(search_ids("suite")).to eq([score.id])

    score.update_columns(title_search_normalized: "Etude")
    expect(search_ids("aria")).to be_empty
    expect(search_ids("etude handel suite")).to eq([score.id])

    score.update_columns(composer_search_normalized: nil)
    expect(search_ids("handel")).to be_empty
  end

  it "updates only instruments and excludes both empty strings and NULL" do
    writes = fts_writes { score.update_columns(instruments: "", title_search_normalized: "Aria") }
    expect(writes).to eq(["scores_instruments_fts"])
    expect(instrument_ids("oboe")).to be_empty
    expect(Score.connection.select_values("SELECT rowid FROM scores_instruments_fts")).not_to include(score.id)

    score.update!(instruments: "Flute")
    expect(instrument_ids("flute")).to eq([score.id])
    score.update!(instruments: nil)
    expect(instrument_ids("flute")).to be_empty
  end

  it "removes both entries on soft delete and restores the current values" do
    score.soft_delete!
    expect(search_ids("aria")).to be_empty
    expect(instrument_ids("oboe")).to be_empty

    expect(fts_writes { score.update!(title: "Prelude", instruments: "Harp") }).to be_empty
    score.restore!
    expect(search_ids("prelude")).to eq([score.id])
    expect(instrument_ids("harp")).to eq([score.id])
  end

  it "moves both entries when the primary key is updated via rowid" do
    Score.where(id: score.id).update_all("rowid = rowid + 1")
    expect(search_ids("aria")).to eq([score.id + 1])
    expect(instrument_ids("oboe")).to eq([score.id + 1])
  end
end
