# frozen_string_literal: true

require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe SmdChoralVoicings do
  include ActiveSupport::Testing::Assertions
  include ActiveRecord::Assertions::QueryAssertions

  let!(:score) { create(:smd_choral_score) }

  def edition(category = "SSA Choir", **attributes)
    create(:smd_choral_score, smd_category: category, **attributes)
  end

  it "returns at most three different voicings in hub order in one query without derived voicing or availability" do
    edition("TTBB Choir")
    sab = edition("SAB Choir", instruments: "Choir (sab), Piano")
    ssa = edition("SSA Choir", voicing: "SSA", available_for_sale: true)
    two_part = edition("2-Part Choir", instruments: "2 part choir", voicing: "2-Part")

    assert_queries_count(1) { expect(described_class.for(score)).to eq([two_part, ssa, sab]) }
    expect(described_class.for(two_part)).to eq([score, ssa, sab])
  end

  it "accepts a credited arranger listed first without treating every first name as the arranger" do
    attrs = { composer: "West, Ada", artist: "Ada West", contributors: ["Ada West", "Mira North"] }
    score.update!(attrs)
    other = edition(**attrs)
    expect(described_class.for(score)).to eq([other])
  end

  it "keeps the artist, composer and arranger separate when all three are credited" do
    attrs = { artist: "Jo Hill", contributors: ["Jo Hill", "Mira North", "Ada West"] }
    score.update!(attrs)
    other = edition(**attrs)
    edition(**attrs, composer: "Hill, Jo")
    edition(**attrs, contributors: ["Jo Hill", "Ada West", "Mira North"])

    expect(described_class.for(score)).to eq([other])
  end

  it "keeps Mixed and Treble distinct even when the normalizer shortens both to 3-Part" do
    score.update!(smd_category: "3-Part Mixed Choir", voicing: "3-Part", instruments: "3-Part Mixed Choir")
    treble = edition("3-Part Treble Choir", voicing: "3-Part", instruments: "3 part treble choir")

    expect(described_class.for(score)).to eq([treble])
    expect(described_class.for(treble)).to eq([score])
  end

  [["SSA Choir", "3-Part Treble Choir"], ["SAB Choir", "3-Part Mixed Choir"], ["2-Part Choir", "TB Choir"]].each do |first, second|
    it "does not offer #{first} and #{second} to each other or together" do
      preferred = edition(first)
      overlapping = edition(second)
      expect(described_class.for(preferred)).to eq([score])
      expect(described_class.for(overlapping)).to eq([score])

      ssaa = edition("SSAA Choir")
      tbb = edition("TBB Choir")
      expect(described_class.for(score)).to eq([preferred, ssaa, tbb])
    end
  end

  it "vetoes contradictory accompaniment and lyrics languages, including between alternatives" do
    piano = edition(instruments: "SSA, Piano", lyrics_language: "en")
    organ = edition("SAB Choir", instruments: "SAB, Organ", lyrics_language: "en")
    german = edition("TTBB Choir", part_names: "Choir, Piano", lyrics_language: "de")

    expect(described_class.for(score)).to eq([piano])
    [piano, organ, german].each { |other| expect(described_class.for(other)).to eq([score]) }
  end

  it "compares both sources of accompaniment without inferring it from a generic choir label" do
    score.update!(instruments: "SATB, Piano", lyrics_language: "en")
    other = edition(instruments: "SSA, Organ", lyrics_language: "en")
    expect(described_class.for(score)).to be_empty
    expect(described_class.for(other)).to be_empty

    other.update!(instruments: "SSA", part_names: "Choir (ssa), Organ")
    expect(described_class.for(score)).to be_empty
    other.update!(part_names: "Choir (ssa), Piano")
    expect(described_class.for(score)).to eq([other])
    other.update!(part_names: nil, has_accompaniment: false)
    expect(described_class.for(score)).to be_empty
  end

  it "compares explicit accompaniment as a set, not in instrument order" do
    score.update!(instruments: "SATB, Piano, Organ")
    other = edition(instruments: "Organ, SSA, Piano")
    expect(described_class.for(score)).to eq([other])
    other.update!(instruments: "SSA, Piano")
    expect(described_class.for(score)).to be_empty
  end

  it "does not use a language or accompaniment match to resolve duplicate editions" do
    score.update!(instruments: "SATB, Piano", lyrics_language: "en")
    edition(instruments: "SSA, Piano", lyrics_language: "en")
    edition(instruments: "SSA, Organ", lyrics_language: "de")
    expect(described_class.for(score)).to be_empty
  end

  it "does not pick an ambiguous target or link from an ambiguous current voicing" do
    first = edition
    second = edition(page_count: 21)
    unique = edition("SAB Choir")

    expect(described_class.for(score)).to eq([unique])
    [first, second].each { |other| expect(described_class.for(other)).to be_empty }
  end

  it "never infers uniqueness from a truncated pool" do
    edition
    described_class::CATEGORIES.size.times { edition("SAB Choir") }

    expect(described_class.for(score)).to be_empty
  end

  it "compares the original title, arranger, accidentals and work number even when the search key collides" do
    score.update!(title: "Noël in F♯ Op. 6/1 (arr. Ada West)")
    ["Noël in F Op. 6/1 (arr. Ada West)", "Noël in F♭ Op. 6/1 (arr. Ada West)",
     "Noël in F♯ Op. 6/2 (arr. Ada West)", "Noël in F♯ Op. 6/1 (arr. Eve West)",
     "Noel in F♯ Op. 6/1 (arr. Ada West)"].each do |title|
      edition(title: title).update_column(:title_search_normalized, score.title_search_normalized)
    end
    eligible = edition(title: score.title)

    expect(described_class.for(score)).to eq([eligible])
  end

  it "does not collapse participant roles, different credits, publishers or catalog numbers" do
    score.update!(catalog_number: "Op. 2/1")
    [{ composer: "West, Ada", artist: "Ada West", contributors: score.contributors.reverse },
     { composer: "West, Ada" }, { artist: "Ada West" }, { editor: "Alex North" }, { brand: "West Press" },
     { contributors: ["Mira North", "Ada West", "Jo Hill"] }, { contributors: score.contributors.reverse },
     { catalog_number: "Op. 2/2" }, { catalog_number: nil }].each do |change|
      edition(catalog_number: score.catalog_number, **change)
    end
    eligible = edition(catalog_number: score.catalog_number)

    expect(described_class.for(score)).to eq([eligible])
  end

  it "requires an explicit, confirmed arranger and meaningful names, not an unordered bag of credits" do
    [{ title: "Lumière du matin" }, { title: "Lumière du matin (arr. Eva West)" },
     { title: "Morning (arr. Mira North) (arr. Ada West)" }, { composer: "Uncredited, Alex" },
     { title_search_normalized: nil }, { contributors: [] }, { contributors: ["Mira North", "Ada West", nil] },
     { contributors: ["Ada West", "Mira North"] }, { contributors: ["Mira North", "Ada West", "N/A"] },
     { artist: nil }, { composer: "  Tradicional " }, { composer: "Unknown" }, { brand: "" }].each do |change|
      score.reload.assign_attributes(change)
      assert_no_queries { expect(described_class.for(score)).to be_empty }
    end
  end

  it "rejects known placeholders in any credit, even when both editions agree" do
    attrs = { composer: "Unknown Composer", artist: "Unknown Composer", contributors: ["Unknown Composer", "Ada West"] }
    score.update!(attrs)
    other = edition(**attrs)
    [score, other].each { |row| assert_no_queries { expect(described_class.for(row)).to be_empty } }

    [score, other].each do |row|
      row.update!(composer: "Mira North", artist: "Mira North", contributors: ["Mira North", "Ada West", "Traditional Irish Melody"])
    end
    assert_no_queries { expect(described_class.for(score)).to be_empty }
  end

  it "does not read ordinary title words as codes or apply the person veto to works or publishers" do
    attrs = { composer: "Unknown Mortal Orchestra", artist: "Unknown Mortal Orchestra", brand: "Traditional Press",
              contributors: ["Unknown Mortal Orchestra", "Ada West"] }
    other = edition(**attrs)
    ["As It Was", "At The Hop", "Baba Yetu", "It's A Folk Song", "The Cat Sat Down",
     "Pour sa gloire", "Sa voix", "Morning Light (Baba)"].each do |work|
      score.update!(**attrs, title: "#{work} (arr. Ada West)")
      other.update!(title: score.title)
      expect(described_class.for(score)).to eq([other])
    end
  end

  ["SSATBB", "S\u2011S\u2011A\u2011B", "saattbb", "sa"].each do |code|
    it "vetoes (#{code}) even in identical SATB and SSA titles" do
      score.update!(title: "Morning Light (#{code}) (arr. Ada West)")
      other = edition(title: score.title)
      [score, other].each { |row| assert_no_queries { expect(described_class.for(row)).to be_empty } }
    end
  end

  it "vetoes generic titles, parts, packages, audio and explicit scorings even with the same arranger" do
    ["Ave Maria", "Gloria", "Unknown", "N/A", "Morning Light - Flute", "Morning Light (ComboPak)",
     "Morning Light (VoiceTrax)", "Morning Light (Audio)", "Morning Light (Full Performance)",
     "Morning Light (SSAB)", "Morning Light (SSATB)", "Morning Light (SATB)", "Morning Light (3-Part Mixed)",
     "Morning Light (S.S.A.B.)", "Morning Light (STB)", "Morning Light (ATB)", "Morning Light (SSAATTBB)",
     "Morning Light (SAA)", "Morning Light (SATTB)", "Morning Light (AATTBB)", "Morning Light SA", "Morning Light TB",
     "Morning Light (S A T B)", "Morning Light (s-a-b)", "Morning Light S/T/B", "Morning Light (T. T. B. B.)",
     "Morning Light (2Part)", "Morning Light (Alto 1)"].each do |work|
      score.title = "#{work} (arr. Ada West)"
      assert_no_queries { expect(described_class.for(score)).to be_empty }
    end
  end

  [{ source: "stretta", price_eur: 3 }, { smd_category: "Choir" }, { smd_category: "SSAB Choir" },
   { smd_category: "Choir Instrumental Pak" }, { smd_category: "SSA Choir Audio - Full Performance" },
   { group_key: "singleton", is_group_representative: true }, { deleted_at: Time.current },
   { voicing: "SATB" }, { voicing: "SSAB" }, { instruments: "Choir (ssab), Piano" }, { part_names: "SSAB" },
   { instruments: "SSA / SAB", voicing: "SSA" }, { instruments: "Piano Solo" }, { has_vocal: false },
   { is_instrumental: true, has_vocal: true }, { page_count: nil },
   { instruments: "SSA, Piano", part_names: "Choir, Organ" }, { instruments: "SSA, Piano", has_accompaniment: false },
   { smd_category: "3-Part Mixed Choir", instruments: "3-Part Treble Choir", voicing: "3-Part" },
   { smd_category: "3-Part Treble Choir", instruments: "3 part mixed choir" },
   { main_instrument: "Band" }, { arrangement_category: "Audio" }, { page_count: 0 },
   { external_id: "not-numeric" }, { external_id: nil }, { price_usd: 0 }, { price_usd: nil },
   { available_for_sale: false }].each do |change|
    it "rejects #{change.inspect} on either side" do
      other = edition(**change)
      assert_no_queries { expect(described_class.for(other)).to be_empty }
      expect(described_class.for(score)).to be_empty
    end
  end

  it "rejects suppressed duplicates and conflicting extents or keys in either direction" do
    [edition(duplicate_of: score), edition("TB Choir", page_count: 57),
     edition("SAB Choir", key_signature: "F#"), edition("TBB Choir", time_signature: "3/4")].each do |other|
      expect(described_class.for(other)).to be_empty
    end
    expect(described_class.for(score)).to be_empty
  end
end
