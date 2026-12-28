# frozen_string_literal: true

require "rails_helper"

RSpec.describe SearchTextGenerator, "extraction inputs" do
  let(:client) { instance_double(LlmClient) }
  let(:generator) { described_class.new(client:) }
  let(:prose) { "Sample edition with a catalogue note. The original source includes an editorial introduction to the work." }

  def generate_with_metadata(score, description: prose)
    expect(client).to receive(:chat_json) do |prompt|
      yield JSON.parse(prompt.match(%r{<data>(.*?)</data>}m)[1])
      { "description" => description }
    end
    generator.generate(score)
  end

  it "omits failed measurements from the prompt, fingerprint and CPDL suffix until a successful retry" do
    score = build(:score, :cpdl, extraction_status: :failed, extraction_error: "old error", music21_version: "old",
                  language: "Latin", description: "Source note", voicing: "SoloS", has_vocal: true,
                  num_parts: 1, part_names: "Soprano", pitch_range_per_part: { "Soprano" => { "low" => "C4", "high" => "A5" } },
                  key_signature: "E minor", time_signature: "7/8", tempo_marking: "Allegro", computed_difficulty: 4,
                  estimated_duration_seconds: 180, chromatic_ratio: 0.1)
    result = generate_with_metadata(score) do |data|
      expect(data).to include("language" => "Latin", "cpdl_description" => "Source note", "voicing" => "SoloS",
                              "has_vocal" => true, "is_instrumental" => false)
      expect(data.keys).not_to include("key_signature", "time_signature", "tempo_marking", "difficulty_level",
                                      "duration_minutes", "chromatic_passages", "num_parts")
    end
    expect(result).to be_success
    expect(result.description).to eq(prose)
    score.assign_attributes(tempo_marking: "Presto", computed_difficulty: 5, key_signature: "G major")
    expect(generator.fingerprint(score)).to eq(result.fingerprint)

    score.extraction_status = :extracted
    retry_result = generate_with_metadata(score, description: "#{prose} This edition is virtuosic.") do |data|
      expect(data).to include("tempo_marking" => "Presto", "key_signature" => "G major", "difficulty_level" => "virtuosic",
                              "duration_minutes" => "about 3 minutes", "chromatic_passages" => "low")
    end
    expect(retry_result).to be_success
    expect(retry_result.description).to end_with("Soprano: C4–A5.")
    expect(retry_result.fingerprint).not_to eq(result.fingerprint)
  end

  it "keeps independent grades and imported signatures without requiring a successful extraction" do
    score = build(:score, :pdmx, extraction_status: :failed, key_signature: "A major", time_signature: "3/4", has_vocal: false,
                  pedagogical_grade: "Grade 3", computed_difficulty: 4, tempo_marking: "Presto")
    result = generate_with_metadata(score, description: "#{prose} Grade 3.") do |data|
      expect(data).to include("key_signature" => "A major", "time_signature" => "three-four (waltz time)", "difficulty_level" => "Grade 3",
                              "has_vocal" => false, "is_instrumental" => true)
      expect(data).not_to have_key("tempo_marking")
    end
    expect(result).to be_success
  end

  it "keeps Stretta's edition data independent of MusicXML" do
    score = build(:score, :stretta, extraction_status: :no_musicxml, tempo_marking: "Presto", computed_difficulty: 5,
                  stretta_metadata: { "raw_title" => "Sample edition", "instrument" => "Violine" })
    result = generate_with_metadata(score) do |data|
      expect(data).to eq("title" => "Sample edition", "scoring" => "Violine")
    end
    expect(result).to be_success
  end

  [true, false].each do |vocal|
    it "omits raw SMD vision has_vocal=#{vocal} on failure but keeps a normalized decision" do
      score = build(:score, :smd, extraction_status: :failed, has_vocal: vocal)
      result = generate_with_metadata(score) do |data|
        expect(data.keys).not_to include("has_vocal", "is_instrumental")
      end
      expect(result).to be_success

      score.has_vocal_status = :normalized
      result = generate_with_metadata(score) do |data|
        expect(data).to include("has_vocal" => vocal, "is_instrumental" => !vocal)
      end
      expect(result).to be_success
    end
  end

  it "uses SMD preview markings only after vision success and never supplies XML-only difficulty" do
    score = build(:score, :smd, extraction_status: :failed, key_signature: "G major", time_signature: "5/8",
                  tempo_marking: "Presto", computed_difficulty: 4, brand: "Example Press")
    result = generate_with_metadata(score) do |data|
      expect(data["brand"]).to eq("Example Press")
      expect(data.keys).not_to include("key_signature", "time_signature", "tempo_marking", "difficulty_level")
    end
    expect(result).to be_success

    score.extraction_status = :vision_extracted
    result = generate_with_metadata(score) do |data|
      expect(data).to include("tempo_marking" => "Presto", "key_signature" => "G major", "time_signature" => "5/8")
      expect(data).not_to have_key("difficulty_level")
    end
    expect(result).to be_success
  end
end
