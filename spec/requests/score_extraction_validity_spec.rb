# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Score extraction validity", type: :request do
  let(:measurements) do
    { lowest_pitch: "C3", highest_pitch: "G5", pitch_range_per_part: { "Soprano" => { "low" => "C4", "high" => "G5" } },
      tempo_marking: "Andante", tempo_bpm: 75, estimated_duration_seconds: 180, measure_count: 81,
      texture_type: "polyphonic", computed_difficulty: 5, melodic_complexity: 0.9, lyrics_language: "it",
      key_signature: "D minor", time_signature: "7/8", num_parts: 3 }
  end

  def show(score, locale: nil)
    get score_path(id: score.id, locale:)
    expect(response).to have_http_status(:ok)
    @page = Nokogiri::HTML(response.body)
  end

  def facts
    @page.css(".score-fact-value").map { |node| node.text.squish }
  end

  def structured_data
    JSON.parse(@page.at_css('script[type="application/ld+json"]').text)
  end

  [nil, :de].each do |locale|
    it "withholds stale XML facts in #{locale || :en} without losing catalogue data or the stored measurements" do
      score = create(:score, :cpdl, **measurements, extraction_status: :failed, music21_version: "old",
                     language: "Latin", lyrics: "Example text", voicing: "SoloS", page_count: 6)
      show(score, locale:)

      expect(facts).to contain_exactly("SoloS", "6", locale ? "Latein" : "Latin")
      expect(@page.css(".vocal-ranges, .difficulty-meter")).to be_empty
      expect(@page.at_css('meta[name="description"]')["content"]).not_to include("D minor")
      expect(structured_data.keys).not_to include("musicalKey", "timeRequired")
      expect(structured_data.fetch("lyrics")).to include("inLanguage" => "Latin", "text" => "Example text")
      expect(score.reload.lowest_pitch).to eq("C3")
    end
  end

  it "shows a successful retry despite the previous error, including the new measurements" do
    score = create(:score, :cpdl, **measurements, extraction_status: :extracted, music21_version: "old",
                   mxl_path: "test.mxl", lyrics: "Example text")
    extractor = Music21Extractor.new(score)
    allow(extractor).to receive(:download_mxl).and_return("test.mxl")
    allow(extractor).to receive(:run_python).and_return(
      { "extraction_status" => "failed", "extraction_error" => "unreadable" },
      measurements.stringify_keys.merge("extraction_status" => "extracted", "music21_version" => "new",
                                        "highest_pitch" => "A5", "duration_seconds" => 150, "simultaneous_note_avg" => 1.0)
    )

    expect(extractor.extract).to be(false)
    show(score)
    expect(facts).to be_empty
    expect(@page.css(".vocal-ranges, .difficulty-meter")).to be_empty
    expect(score.reload.highest_pitch).to eq("G5")

    expect(extractor.extract).to be(true)
    show(score)
    expect(facts).to include("C3 – A5", "Andante (75)", "~2 min 30 sec", "81", "Monophonic", "D minor", "7/8", "3")
    expect(@page.css(".vocal-range-row").size).to eq(1)
    expect(structured_data).to include("musicalKey" => "D minor", "timeRequired" => "PT2M30S")
    expect(structured_data.dig("lyrics", "inLanguage")).to eq("it")
  end

  it "does not revive the old analysis while pending or when the file is gone" do
    score = create(:score, **measurements, extraction_status: :pending, music21_version: "old", duration_seconds: 210)
    show(score)
    expect(facts).to be_empty
    expect(Music21Extractor.extract(score)).to be(false)
    expect(score.reload).to be_extraction_no_musicxml
    show(score)
    expect(facts).to be_empty
    expect(@page.css(".vocal-ranges, .difficulty-meter")).to be_empty
    expect(structured_data).not_to have_key("timeRequired")
  end

  it "keeps imported signatures, part count and legacy complexity after a first failure" do
    score = create(:score, :pdmx, **measurements, extraction_status: :failed, complexity: 2, computed_difficulty: nil)
    show(score)
    expect(facts).to contain_exactly("D minor", "7/8", "3")
    expect(@page.css(".difficulty-block.is-filled").size).to eq(2)
    expect(structured_data["musicalKey"]).to eq("D minor")
  end

  it "uses SMD preview markings only on vision success, never treating a publisher range as a measured part" do
    score = create(:score, :smd, **measurements, pitch_range: "Publisher span", pedagogical_grade: "Grade 4", preview_image_url: nil)
    show(score)
    expect(facts).to include("Publisher span")
    expect(facts).not_to include("Andante (75)")

    score.update!(extraction_status: :vision_extracted)
    show(score)
    expect(facts).to include("Publisher span", "Andante (75)", "D minor", "7/8")
    expect(facts).not_to include("81", "~3 min", "Polyphonic", "C3 – G5")
    expect(@page.css(".vocal-ranges")).to be_empty

    score.update!(extraction_status: :failed)
    show(score)
    expect(facts).to include("Publisher span")
    expect(facts).not_to include("Andante (75)", "D minor", "7/8")
    expect(@page.at_css(".difficulty-meter").text).to include("Grade 4")
    expect(structured_data).not_to have_key("musicalKey")
  end
end
