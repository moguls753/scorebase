# frozen_string_literal: true

require "rails_helper"

RSpec.describe "LLM score responses" do
  let(:client) { LlmClient.new(backend: :lmstudio) }
  let(:scores) { build_list(:score, 3) }

  [
    [VoicingNormalizer, :normalize, { voicing: "SA", instruments: "SA, Piano" }, { voicing: "SA" }],
    [InstrumentInferrer, :infer, { instruments: "Piano" }, { instruments: ["Piano"] }],
    [GenreInferrer, :infer, { genre: "Mass" }, { genre: "  " }],
    [PedagogicalGradeInferrer, :infer, { grade_international: "Grade 4" }, { grade_international: 4 }],
    [VocalDetector, :detect, { has_vocal: false }, { has_vocal: "false" }]
  ].each do |service, operation, valid, malformed|
    describe service do
      let(:parser) { described_class.new(client: client) }
      subject(:results) { parser.public_send(operation, scores) }

      it "orders bare array results by the one-based prompt numbers" do
        allow(client).to receive(:chat).and_return([
          valid.merge(id: "3", confidence: "medium"),
          valid.merge(id: 1, confidence: "low"),
          valid.merge(id: "2", confidence: "high")
        ].to_json)

        expect(results).to all(be_success)
        expect(results.map(&:confidence)).to eq(%w[low high medium])
      end

      it "fails missing and malformed slots without losing a valid neighbor" do
        allow(client).to receive(:chat).and_return({ results: [valid.merge(id: 3), malformed.merge(id: 2)] }.to_json)

        expect(results.map(&:success?)).to eq([false, false, true])
        expect(results.first(2).map(&:error)).to all(be_present)
      end

      it "rejects duplicates before payload validation, idless rows and unsolicited IDs" do
        allow(client).to receive(:chat).and_return({ results: [
          valid.merge(id: 2), valid, valid.merge(id: "2"), valid.merge(id: 4),
          valid.merge(id: 1), { id: 1 }, valid.merge(id: 2)
        ] }.to_json)

        expect(results.map(&:success?)).to eq([false, false, false])
      end

      it "reports a failure for every requested slot on an empty response" do
        allow(client).to receive(:chat).and_return('{"results":[]}')

        expect(results.map(&:success?)).to eq([false, false, false])
      end

      it "retains the JSON error for every requested slot" do
        allow(client).to receive(:chat).and_return("{")

        expect(results.map(&:error)).to eq(["JSON parse error"] * 3)
      end

      it "also rejects missing or malformed fields on a single query" do
        allow(client).to receive(:chat).and_return("{}", malformed.to_json)

        2.times { expect(parser.public_send(operation, scores.first).first).not_to be_success }
      end
    end
  end

  it "ignores non-rows and noncanonical IDs without conflicting with a valid ID" do
    invalid_ids = [nil, true, [1], { id: 1 }, 0, -1, 1.0, 1.5, "01", "+1", " 1", "1\n", "1x", "2.0"]
    rows = invalid_ids.map { |id| { id: id, instruments: "Violin" } }
    rows.push(nil, 2, "bad", [], { id: "1", instruments: "Piano" })
    allow(client).to receive(:chat).and_return(rows.to_json)

    results = InstrumentInferrer.new(client: client).infer(scores)

    expect(results.map(&:instruments)).to eq(["Piano", nil, nil])
    expect(results.map(&:success?)).to eq([true, false, false])
  end

  it "rejects partial voicing pairs and unusable instruments" do
    allow(client).to receive(:chat).and_return([
      { id: 1, voicing: nil, instruments: "Piano" },
      { id: 2, voicing: "SA", instruments: nil },
      { id: 3, voicing: "SA", instruments: " " }
    ].to_json)

    expect(VoicingNormalizer.new(client: client).normalize(scores)).to all(have_attributes(success?: false, found?: false))
  end

  it "keeps a nullable German grade optional but does not store a structured value" do
    allow(client).to receive(:chat).and_return([
      { id: 1, grade_international: "Grade 4" },
      { id: 2, grade_international: "Grade 4", grade_german: nil },
      { id: 3, grade_international: "Grade 4", grade_german: ["Mittelstufe I"] }
    ].to_json)

    results = PedagogicalGradeInferrer.new(client: client).infer(scores)
    expect(results.map(&:grade)).to eq(["Grade 4", "Grade 4", nil])
    expect(results.last).not_to be_success
  end
end
