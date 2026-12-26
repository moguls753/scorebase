# frozen_string_literal: true

require "rails_helper"

RSpec.describe HubDataBuilder do
  let(:memory_store) { ActiveSupport::Cache::MemoryStore.new }

  before do
    allow(Rails).to receive(:cache).and_return(memory_store)
  end

  describe ".warm_all" do
    it "caches all hub data types" do
      described_class.warm_all

      expect(Rails.cache.read(described_class::COMPOSERS_KEY)).to be_an(Array)
      expect(Rails.cache.read("hub/genres")).to be_an(Array)
      expect(Rails.cache.read("hub/instruments")).to be_an(Array)
      expect(Rails.cache.read("hub/periods")).to be_an(Array)
      expect(Rails.cache.read("hub/ensembles")).to be_an(Array)
    end
  end

  describe ".warm_large_hubs" do
    it "refreshes broad hub metadata, counting only visible cards for period combinations" do
      allow(described_class).to receive(:instruments).and_return([
        { name: "Piano", slug: "piano", count: 20_000 }, { name: "Horn", slug: "horn", count: 6 }
      ])
      allow(described_class).to receive(:periods).and_return([{ name: "Modern", slug: "modern", count: 20_000 }])
      scores = create_list(:score, 6, instruments: "Piano, Horn", period: "20th Century", pedagogical_grade: "Grade 4",
                           composer: "Example", genre: "Motet", genre_status: "normalized")
      scores.last.update!(duplicate_of: scores.first)
      Rails.cache.write("hub/count/instrument/piano", 9)

      described_class.warm_large_hubs

      expect(Rails.cache.read("hub/count/instrument/piano")).to eq(6)
      expect(Rails.cache.read("hub/count/instrument-difficulty/piano/intermediate")).to eq(6)
      expect(Rails.cache.read("hub/count/period-instrument/modern/piano")).to eq(5)
      expect(Rails.cache.read("hub/count/instrument/horn")).to be_nil
      expect(Rails.cache.read("hub/filters/instrument/piano")[:composers].pluck(:name)).to eq(["Example"])
      expect(Rails.cache.read("hub/filters/period/modern")[:instruments].pluck(:name)).to contain_exactly("Piano", "Horn")
    end
  end

  describe ".top_instruments_for" do
    it "returns no links for a noncanonical period on a cache miss" do
      expect(described_class.top_instruments_for(:period, "Contemporary")).to eq([])
    end

    it "keeps the route's composer in the directory, XML input and warm instrument cache" do
      ["Rene Test", "René Test"].each do |name|
        ComposerMapping.create!(original_name: name, normalized_name: name)
      end
      create_list(:score, 11, composer: "René Test", instruments: "Voice")
      create_list(:score, 10, composer: "Rene Test", instruments: "Piano")

      [false, true].each do |warm|
        described_class.warm_all if warm
        expect(described_class.composers.pluck(:name)).to eq(["René Test"])
        expect(described_class.find_by_slug(:composers, "rene-test")).to eq("René Test")
        expect(described_class.top_instruments_for(:composer, "Rene Test").pluck(:slug)).to eq(["piano"])
        expect(described_class.top_instruments_for(:composer, "René Test").pluck(:slug)).to eq(["voice"])
      end
    end

    it "skips hidden parts before taking the limit but preserves a serving five-card target" do
      create_list(:score, 11, :smd, composer: "Alice", instruments: "Trumpet", group_key: "suite", is_group_representative: false)
      create_list(:score, 5, composer: "Alice", instruments: "Guitar")
      create_list(:score, 5, :smd, composer: "Alice", instruments: "Guitar", group_key: "duet", is_group_representative: false)
      create_list(:score, 9, composer: "Alice", instruments: "Violin")

      expect(described_class.top_instruments_for(:composer, "Alice", limit: 1).pluck(:slug, :count)).to eq([["guitar", 5]])
    end

    it "counts the same matches as FTS in one cold query and caches the full ranking" do
      composer = "Example, Alice"
      create_list(:score, 10, composer: composer, instruments: "Bass, Double Reed, Flute, PIANO")
      create(:score, composer: composer, instruments: "Piano")
      create(:score, composer: composer, instruments: "Piano", deleted_at: 1.day.ago)
      create(:score, composer: "Other", instruments: "Piano")

      queries = []
      capture = ->(*args) { queries << args.last[:sql] if args.last[:sql].include?('FROM "scores"') }
      ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        expect(described_class.top_instruments_for(:composer, composer, limit: 1).first[:count]).to eq(11)
        expect(described_class.top_instruments_for(:composer, composer).pluck(:slug, :count))
          .to contain_exactly(["piano", 11], ["double-bass", 10], ["flute", 10])
      end
      expect(queries.size).to eq(1)
    end
  end

  describe ".ensembles" do
    it "includes an allowlisted category meeting the threshold and excludes below-threshold and non-allowlisted values" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }  # allowlisted, >= THRESHOLD
      5.times  { create(:score, :smd, smd_category: "Orchestra") }     # allowlisted, below THRESHOLD
      12.times { create(:score, :smd, smd_category: "Piano Solo") }    # not allowlisted (a format), huge

      names = described_class.ensembles.map { |e| e[:name] }

      expect(names).to include("Concert Band")
      expect(names).not_to include("Orchestra")   # below threshold
      expect(names).not_to include("Piano Solo")  # not in allowlist
    end

    it "counts only deduplicated arrangements (reps + ungrouped), not hidden members" do
      create(:score, :smd, smd_category: "Concert Band", group_key: "g", is_group_representative: true)
      # hidden members of the same arrangement must not inflate the count
      3.times { create(:score, :smd, smd_category: "Concert Band", group_key: "g", is_group_representative: false) }
      11.times { create(:score, :smd, smd_category: "Concert Band") } # ungrouped reps

      concert_band = described_class.ensembles.find { |e| e[:name] == "Concert Band" }

      expect(concert_band[:count]).to eq(12) # 1 rep + 11 ungrouped, members excluded
      expect(concert_band[:slug]).to eq("concert-band")
    end
  end

  describe ".ensemble_groups" do
    it "buckets threshold-meeting categories into instrumental and choral groups" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }
      12.times { create(:score, :smd, smd_category: "SATB Choir") }

      groups = described_class.ensemble_groups

      expect(groups[:instrumental].map { |e| e[:name] }).to include("Concert Band")
      expect(groups[:instrumental].map { |e| e[:name] }).not_to include("SATB Choir")
      expect(groups[:choral].map { |e| e[:name] }).to include("SATB Choir")
      expect(groups[:choral].map { |e| e[:name] }).not_to include("Concert Band")
    end
  end

  describe ".genres" do
    it "returns items with correct structure" do
      # Genres require normalized status and must be in VALID_GENRES allowlist
      12.times { create(:score, genre: "Mass", genre_status: "normalized") }

      genres = described_class.genres

      expect(genres.first).to include(:name, :slug, :count)
    end

    it "only includes items meeting threshold from allowlist" do
      # "Mass" and "Hymn" are in VALID_GENRES, "Rarestuff" is not
      5.times { create(:score, genre: "Mass", genre_status: "normalized") }
      12.times { create(:score, genre: "Hymn", genre_status: "normalized") }
      12.times { create(:score, genre: "Rarestuff", genre_status: "normalized") }

      genres = described_class.genres

      expect(genres.map { |g| g[:name] }).to include("Hymn")
      expect(genres.map { |g| g[:name] }).not_to include("Mass") # below threshold
      expect(genres.map { |g| g[:name] }).not_to include("Rarestuff") # not in allowlist
    end
  end

  describe ".periods" do
    it "only includes items meeting threshold" do
      # Periods now use the period field, not genre
      5.times { create(:score, period: "Baroque") }
      12.times { create(:score, period: "Romantic") }

      periods = described_class.periods

      expect(periods.map { |p| p[:name] }).to include("Romantic")
      expect(periods.map { |p| p[:name] }).not_to include("Baroque")
    end

    it "maps period variants to canonical names" do
      # "Contemporary" should be counted under "Modern"
      12.times { create(:score, period: "Contemporary") }

      periods = described_class.periods
      modern = periods.find { |p| p[:name] == "Modern" }

      expect(modern[:count]).to eq(12)
    end
  end

  describe ".find_by_slug" do
    it "returns the name for a valid slug" do
      12.times { create(:score, genre: "Mass", genre_status: "normalized") }

      expect(described_class.find_by_slug(:genres, "mass")).to eq("Mass")
    end

    it "returns nil for invalid slug" do
      expect(described_class.find_by_slug(:genres, "nonexistent")).to be_nil
    end

    it "resolves an ensemble slug to its exact smd_category name" do
      12.times { create(:score, :smd, smd_category: "Concert Band") }

      expect(described_class.find_by_slug(:ensembles, "concert-band")).to eq("Concert Band")
    end

    it "serves a hub between SERVE_THRESHOLD and THRESHOLD without listing it" do
      7.times { create(:score, genre: "Motet", genre_status: "normalized") }

      expect(described_class.find_by_slug(:genres, "motet")).to eq("Motet")
      expect(described_class.genres.map { |g| g[:slug] }).not_to include("motet")
    end

    it "returns nil below SERVE_THRESHOLD" do
      4.times { create(:score, genre: "Motet", genre_status: "normalized") }

      expect(described_class.find_by_slug(:genres, "motet")).to be_nil
    end

    # The listed hub is the case that used to 404: it is in this morning's list at 12
    # and drops to 7 by noon, so the gate has to read SERVE_THRESHOLD, not THRESHOLD.
    it "keeps serving a listed hub whose live count fell below THRESHOLD" do
      scores = 12.times.map { create(:score, genre: "Motet", genre_status: "normalized") }
      expect(described_class.genres.map { |g| g[:slug] }).to include("motet")

      scores.last(5).each(&:destroy)

      expect(described_class.find_by_slug(:genres, "motet")).to eq("Motet")
    end

    it "returns nil for a bogus ensemble slug" do
      expect(described_class.find_by_slug(:ensembles, "nonexistent")).to be_nil
    end

    it "gates an ensemble on the deduped rep count, not part-inflated rows" do
      # 3 reps (< SERVE_THRESHOLD) + 8 hidden members of one arrangement. Without
      # deduplicate_arrangements the 11 rows would wrongly qualify the category.
      3.times { create(:score, :smd, smd_category: "Concert Band") }
      8.times { create(:score, :smd, smd_category: "Concert Band", group_key: "g", is_group_representative: false) }

      expect(described_class.find_by_slug(:ensembles, "concert-band")).to be_nil
    end

    it "looks past decoys and rechecks the cached instrument serve band after a soft delete" do
      create_list(:score, 8, instruments: "English Horn")
      horns = create_list(:score, 9, instruments: "Baritone Horn")

      expect(described_class.instruments.pluck(:slug)).not_to include("horn")
      expect(described_class.find_by_slug(:instruments, "horn")).to eq("Horn")

      horns.first(4).each(&:soft_delete!)
      expect(described_class.find_by_slug(:instruments, "horn")).to eq("Horn")

      horns.last.soft_delete!
      expect(described_class.find_by_slug(:instruments, "horn")).to be_nil
    end

    it "rechecks cached ensembles on visible arrangements but instruments on all active scores" do
      scores = create_list(:score, 10, :smd, smd_category: "Concert Band", instruments: "Piano")
      expect(described_class.ensembles.pluck(:count)).to eq([10])
      expect(described_class.instruments.pluck(:count)).to eq([10])

      scores.last(5).each { |score| score.update!(group_key: "parts", is_group_representative: false) }
      expect(described_class.find_by_slug(:ensembles, "concert-band")).to eq("Concert Band")

      scores[4].update!(duplicate_of: scores.first)
      expect(described_class.find_by_slug(:ensembles, "concert-band")).to be_nil
      expect(described_class.find_by_slug(:instruments, "piano")).to eq("Piano")
    end

    it "returns nil when cached item no longer meets threshold (stale cache)" do
      # Create scores to meet threshold - use valid genre from allowlist
      scores = 12.times.map { create(:score, genre: "Hymn", genre_status: "normalized") }

      # Warm cache - will include Hymn with count 12
      Rails.cache.delete("hub/genres")
      genres = described_class.genres
      expect(genres.find { |g| g[:slug] == "hymn" }).to be_present

      # Delete scores - cache is now stale
      scores.each(&:destroy)

      # Should return nil despite being in cache
      expect(described_class.find_by_slug(:genres, "hymn")).to be_nil
    end
  end

  describe "INSTRUMENT_DECOYS" do
    # Trigram FTS matches substrings, so a new allowlist entry can silently swallow another
    it "declares every allowlisted instrument that contains another one" do
      undeclared = described_class::VALID_INSTRUMENTS.filter_map do |needle|
        supersets = described_class::VALID_INSTRUMENTS.select { |other| other != needle && other.include?(needle) }
        missing = supersets - described_class::INSTRUMENT_DECOYS.fetch(needle, [])
        [ needle, missing ] if missing.any?
      end

      expect(undeclared).to be_empty
    end
  end
end
