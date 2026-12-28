# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Score pitch ranges" do
  def show(score, locale: nil)
    get score_path(score, locale: locale)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def bars(document)
    document.css(".vocal-range-row").to_h do |row|
      [row.at_css(".vocal-range-notes").text, row.at_css(".vocal-range-bar")&.[]("style")]
    end
  end

  it "shows the same music21 flats in the fact, part label and C2–C6 bar in both languages" do
    score = create(:score, extraction_status: :extracted, key_signature: "E- major",
                   lowest_pitch: "E-4", highest_pitch: "E-5", ambitus_semitones: 12,
                   pitch_range_per_part: { "Voice" => { low: "E-4", high: "E-5" } }, voice_ranges: { "Voice" => 12 })

    { nil => "Eb4 – Eb5", de: "es' – es''" }.each do |locale, notes|
      document = show(score, locale:)
      expect(document.css(".score-fact-value").map(&:text)).to include(notes, "E- major")
      expect(bars(document)).to eq(notes => "left: 56.25%; width: 25.0%")
    end
  end

  it "uses the measured intervals for ambiguous octaves, separately for the score and each part" do
    score = create(:score, extraction_status: :extracted, lowest_pitch: "C-1", highest_pitch: "C4", ambitus_semitones: 60,
                   pitch_range_per_part: { "First" => { low: "C-1", high: "C4" }, "Second" => { low: "C-1", high: "C4" } },
                   voice_ranges: { "First" => 60, "Second" => 37 })

    document = show(score, locale: :de)
    expect(document.css(".score-fact-value").map(&:text)).to include("C,,, – c'")
    expect(bars(document).keys).to eq(["C,,, – c'", "Ces, – c'"])
  end

  it "clips to the track, keeps short intervals proportional and only marks pitches on the scale" do
    score = create(:score, extraction_status: :extracted, pitch_range_per_part: {
      "Low" => { low: "G1", high: "C4" }, "High" => { low: "A3", high: "G6" },
      "Below" => { low: "A0", high: "B1" }, "Above" => { low: "C#6", high: "D6" },
      "Short" => { low: "F#4", high: "G4" }, "Top" => { low: "C6", high: "C6" }
    })

    document = show(score)
    expect(document.css(".vocal-range-track").size).to eq(4)
    expect(bars(document)).to eq(
      "G1 – C4" => "left: 0.0%; width: 50.0%", "A3 – G6" => "left: 43.75%; width: 56.25%",
      "A0 – B1" => nil, "C#6 – D6" => nil, "F#4 – G4" => "left: 62.5%; width: 2.08%",
      "C6 – C6" => "left: 100.0%; width: 4px; transform: translateX(-50%)"
    )
  end

  it "keeps just the part names and notes when all parts lie outside the scale" do
    score = create(:score, extraction_status: :extracted, pitch_range_per_part: {
      "Below" => { low: "A0", high: "B1" }, "Above" => { low: "C#6", high: "D6" }
    })

    document = show(score, locale: :de)
    expect(document.css(".vocal-range-part").map(&:text)).to eq(["Below", "Above"])
    expect(document.css(".vocal-range-notes").map(&:text)).to eq(["A,, – H,", "cis''' – d'''"])
    expect(document.css(".vocal-range-track, .vocal-range-bar")).to be_empty
  end

  it "skips unusable or inverted ranges without losing valid parts" do
    score = create(:score, extraction_status: :extracted, lowest_pitch: "E-5", highest_pitch: "E-4", pitch_range_per_part: {
      "Reversed" => { low: "E4", high: "E-4" }, "Missing" => { high: "G5" }, "Broken" => [],
      "Invalid" => { low: "C4", high: "X5" }, "Valid" => { low: "Bb3", high: "F#4" }
    })

    document = show(score, locale: :de)
    expect(document.css(".score-fact-label").text).not_to include("Tonumfang")
    expect(document.css(".vocal-range-part").map(&:text)).to eq(["Valid"])
    expect(bars(document)).to eq("b – fis'" => "left: 45.83%; width: 16.67%")
  end

  it "does not show an empty card for invalid part data" do
    score = create(:score, extraction_status: :extracted, pitch_range_per_part: { "Broken" => { low: "G4", high: "C4" } })
    expect(show(score).css(".score-section-header").text).not_to include("Pitch Ranges")
    score.update!(pitch_range_per_part: "unstructured")
    expect(show(score).css(".vocal-ranges")).to be_empty
  end

  it "does not reinterpret hyphens or accidentals in partner catalogue text" do
    score = create(:score, :smd, pitch_range: "C♯4-D6")
    expect(show(score, locale: :de).css(".score-fact-value").map(&:text)).to include("C♯4-D6")
  end
end
