# frozen_string_literal: true

require "rails_helper"

RSpec.describe SearchTextGenerator do
  let(:client)    { instance_double(LlmClient) }
  let(:generator) { described_class.new(client: client) }

  describe "#template_for" do
    it "uses RICH_PROMPT when music21 extraction succeeded" do
      score = build(:score, source: "pdmx", extraction_status: :extracted)
      expect(generator.send(:template_for, score)).to eq(described_class::RICH_PROMPT)
    end

    it "uses SPARSE_PROMPT for vision-extracted SMD" do
      score = build(:score, :smd, extraction_status: :vision_extracted)
      expect(generator.send(:template_for, score)).to eq(described_class::SPARSE_PROMPT)
    end

    it "uses SPARSE_PROMPT for unextracted IMSLP scores" do
      score = build(:score, source: "imslp", extraction_status: :pending)
      expect(generator.send(:template_for, score)).to eq(described_class::SPARSE_PROMPT)
    end
  end

  describe "#build_sparse_metadata" do
    it "passes the score title through to metadata" do
      score = build(:score, :smd, title: "Good Rockin' Tonight", language: "Unspecified")
      metadata = generator.send(:build_sparse_metadata, score)
      expect(metadata[:title]).to eq("Good Rockin' Tonight")
      expect(metadata).not_to have_key(:language)
    end

    it "includes SMD-specific catalog fields when present" do
      score = build(:score, :smd,
                    artist: "Elvis Presley",
                    brand: "Hal Leonard",
                    arrangement_category: "Guitar",
                    smd_category: "Guitar Tab",
                    tags: "Blues-Jazz-Pop")
      metadata = generator.send(:build_sparse_metadata, score)
      expect(metadata).to include(
        artist: "Elvis Presley",
        brand: "Hal Leonard",
        arrangement_category: "Guitar",
        smd_category: "Guitar Tab",
        tags: "Blues-Jazz-Pop"
      )
    end
  end

  describe "#generate" do
    let(:prose) { "Motet is a canon on Example Tune. The catalogue lists Latin and English as the languages of this setting." }

    it "keeps the CPDL source note intact and appends only measured vocal ranges after generation" do
      score = build(:score, source: "cpdl", extraction_status: :extracted, title: "Motet", language: "Latin, English",
                    description: "A canon on ''Example Tune''. Soprano: c''–g''. Original clefs: c1, c3.", computed_difficulty: nil, pedagogical_grade: nil,
                    has_vocal: true, voicing: "SoloS", num_parts: 3, part_names: "Soprano, BC, BC", ambitus_semitones: 36,
                    pitch_range_per_part: { "Soprano" => { "low" => "F#4", "high" => "E5" }, "BC" => { "low" => "E2", "high" => "E3" } },
                    voice_ranges: { "Soprano" => 10, "BC" => 12 })
      expect(client).to receive(:chat_json) do |prompt|
        data = JSON.parse(prompt.match(%r{<data>\s*(.*?)\s*</data>}m)[1])
        expect(data).to include("title" => "Motet", "language" => "Latin, English", "cpdl_description" => score.description)
        expect(data).not_to include("ambitus", "vocal_part_ranges")
        { "description" => "#{prose} Original clefs: C1, C3." }
      end
      result = generator.generate(score)
      expect(result).to be_success
      expect(result.description).to eq("#{prose} Original clefs: C1, C3. Soprano: F#4–E5.")

      score.pitch_range_per_part = { "BC" => { "low" => "C2", "high" => "C3" }, "Soprano" => { "high" => "E5", "low" => "F#4" } }
      expect(generator.fingerprint(score)).to eq(result.fingerprint)
      score.pitch_range_per_part["Soprano"]["high"] = "G5"
      expect(generator.fingerprint(score)).not_to eq(result.fingerprint)
    end

    it "does not guess ambiguous ranges or accept pitch limits supplied by the model" do
      score = build(:score, source: "cpdl", extraction_status: :extracted, has_vocal: true, voicing: "SoloB", num_parts: 2,
                    computed_difficulty: nil, pedagogical_grade: nil,
                    pitch_range_per_part: { "Voice" => { "low" => "F3", "high" => "E4" }, "Bass" => { "low" => "C3", "high" => "G4" } })
      allow(client).to receive(:chat_json).and_return("description" => prose)
      ["Voice, Piano", "Bass, Bass"].each do |names|
        score.part_names = names
        expect(generator.generate(score).description).to eq(prose)
      end
      allow(client).to receive(:chat_json).and_return("description" => "#{prose} The tenor ranges between F#4 and E5.")
      expect(generator.generate(score)).not_to be_success
    end
  end

  context "with a Stretta edition" do
    let(:metadata) do
      { "raw_title" => "Suite", "instrument" => "2 Klarinetten (B), Klavier", "difficulty" => "2-3",
        "itemtype" => "Partitur und Stimmen", "content" => "<ul><li>Air &amp; Variations</li><li>Gigue</li></ul>",
        "authors" => [{ "role" => "arranger", "name" => "A. Example", "bio" => "Private bio" }],
        "minquantity" => "10", "preview_pdfs" => ["42/score.pdf"] }
    end
    let(:score) { build(:score, :stretta, stretta_metadata: metadata, instruments: "Clarinet", pedagogical_grade: "Grade 8") }

    it "sends original scoring, materials and credits, not shop data or derived grades" do
      expect(client).to receive(:chat_json) do |prompt|
        data = JSON.parse(prompt.match(%r{<data>(.*?)</data>}m)[1])
        expect(data).to include("scoring" => "2 Klarinetten (B), Klavier", "item_type" => "Partitur und Stimmen",
                                "difficulty_level" => "2-3", "contents" => "Air & Variations\nGigue")
        expect(data["authors"]).to eq([{ "role" => "arranger", "name" => "A. Example" }])
        expect(data).not_to include("minquantity", "preview_pdfs")
        { "description" => "Suite for two B-flat clarinets and piano, Grade 2–3." }
      end
      expect(generator.generate(score)).to be_success
    end

    it "rejects shortened or invented grades" do
      allow(client).to receive(:chat_json).and_return({ "description" => "Suite, Grade 2." }, { "description" => "Suite, Grade 8." })
      expect(generator.generate(score).issues).to include("invalid_grade")
      score.stretta_metadata = metadata.except("difficulty")
      expect(generator.generate(score).issues).to include("invalid_grade")
    end

    it "accepts a short description with only title and scoring" do
      score.stretta_metadata = { "raw_title" => "Air", "instrument" => "Flöte" }
      allow(client).to receive(:chat_json).and_return("description" => "Air for flute.")
      expect(generator.generate(score)).to be_success
    end

    it "does not call the model without an original title" do
      score.stretta_metadata = { "vendor" => "Example Press" }
      expect(client).not_to receive(:chat_json)
      expect(generator.generate(score).issues).to include("missing_title")
    end

    it "tracks new contents but ignores reordered metadata and changed preview links" do
      original = generator.fingerprint(score)
      score.stretta_metadata = metadata.to_a.reverse.to_h.merge("preview_pdfs" => ["other.pdf"])
      expect(generator.fingerprint(score)).to eq(original)
      score.stretta_metadata = metadata.merge("content" => "Allemande")
      expect(generator.fingerprint(score)).not_to eq(original)
    end
  end

  describe "#build_rich_metadata" do
    it "excludes SMD-specific catalog fields even when present on score" do
      score = build(:score, source: "pdmx",
                    ambitus_semitones: 36,
                    artist: "Should Not Appear",
                    brand: "Should Not Appear",
                    arrangement_category: "Should Not Appear",
                    smd_category: "Should Not Appear",
                    tags: "Should-Not-Appear")
      metadata = generator.send(:build_rich_metadata, score)
      expect(metadata).not_to include(:artist, :brand, :arrangement_category, :smd_category, :tags, :vocal_part_ranges)
      expect(metadata[:ambitus]).to eq("wide")
    end
  end
end
