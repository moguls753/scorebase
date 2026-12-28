# frozen_string_literal: true

require "rails_helper"

RSpec.describe "LLM score normalization jobs", type: :job do
  let(:client) { instance_double(LlmClient) }

  before { allow(LlmClient).to receive(:new).and_return(client) }

  # Some jobs do not order their query. Check the scores in actual prompt order.
  def run_batch(job, scores, rows)
    prompt = nil
    expect(client).to receive(:chat_json_array).once do |text|
      prompt = text
      rows
    end
    job.perform_now(backend: :lmstudio, batch_size: scores.size)
    scores.sort_by { |score| prompt.index(score.title) }.each(&:reload)
  end

  it "keeps a missing vocal decision separate from false and true" do
    scores = create_list(:score, 4, extraction_status: :extracted, composer_status: :normalized,
      period_status: :normalized, instruments: "Piano", max_chord_span: 9)
    missing, invalid, negative, positive = run_batch(NormalizeHasVocalJob, scores, [
      { "id" => "4", "has_vocal" => true }, { "id" => 3, "has_vocal" => false }, { "id" => 2, "has_vocal" => nil }
    ])

    expect([missing, invalid]).to all(have_attributes(has_vocal_status: "failed", has_vocal: nil, max_chord_span: 9))
    expect(negative).to have_attributes(has_vocal_status: "normalized", has_vocal: false, max_chord_span: 9)
    expect(positive).to have_attributes(has_vocal_status: "normalized", has_vocal: true, max_chord_span: nil)
  end

  it "only normalizes a complete voicing pair and accepts an explicit double null as N/A" do
    scores = create_list(:score, 4, has_vocal_status: :normalized, has_vocal: true, part_names: "Voices",
      voicing: "TB", instruments: "TB, Organ")
    missing, partial, unknown, found = run_batch(NormalizeVoicingJob, scores, [
      { "id" => 4, "voicing" => "S A", "instruments" => "SA, Piano" },
      { "id" => 2, "voicing" => "SSA" }, { "id" => 3, "voicing" => nil, "instruments" => nil }
    ])

    expect([missing, partial]).to all(have_attributes(voicing_status: "failed", instruments_status: "failed",
      voicing: "TB", instruments: "TB, Organ"))
    expect(unknown).to have_attributes(voicing_status: "not_applicable", instruments_status: "not_applicable")
    expect(found).to have_attributes(voicing_status: "normalized", instruments_status: "normalized",
      voicing: "SA", instruments: "SA, Piano")
  end

  it "does not clear the chord span or replace instruments on a missing result" do
    scores = create_list(:score, 3, composer_status: :normalized, period_status: :normalized,
      has_vocal_status: :normalized, has_vocal: false, instruments: "Piano", max_chord_span: 9)
    missing, unknown, found = run_batch(NormalizeInstrumentsJob, scores, [
      { "id" => 3, "instruments" => "Violin" }, { "id" => 2, "instruments" => nil }
    ])

    expect(missing).to have_attributes(instruments_status: "failed", instruments: "Piano", max_chord_span: 9)
    expect(unknown).to have_attributes(instruments_status: "not_applicable", max_chord_span: nil)
    expect(found).to have_attributes(instruments_status: "normalized", instruments: "Violin", max_chord_span: nil)
  end

  it "does not choose a genre from duplicate answers or treat an absent genre as null" do
    scores = create_list(:score, 4, composer_status: :normalized, period_status: :normalized,
      has_vocal_status: :normalized, instruments_status: :normalized, genre: "Original")
    duplicate, missing, unknown, found = run_batch(NormalizeGenresJob, scores, [
      { "id" => 1, "genre" => "Sonata" }, { "id" => "1", "genre" => "Mass" },
      { "id" => 4, "genre" => "Motet" }, { "id" => 3, "genre" => nil }, { "id" => 2 }
    ])

    expect([duplicate, missing]).to all(have_attributes(genre_status: "failed", genre: "Original"))
    expect(unknown.genre_status).to eq("not_applicable")
    expect(found).to have_attributes(genre_status: "normalized", genre: "Motet")
  end

  it "retries explicit unknown grades once, not missing rows, and fails incomplete retries" do
    scores = create_list(:score, 4, composer_status: :normalized, pedagogical_grade: "Grade 2")
    expect(client).to receive(:chat_json).with(include(scores[1].title)).once.and_return({ "grade_international" => nil })
    expect(client).to receive(:chat_json).with(include(scores[2].title)).once.and_return({})
    missing, unknown, broken_retry, found = run_batch(NormalizePedagogicalGradeJob, scores, [
      { "id" => 4, "grade_international" => "Grade 5", "grade_german" => "Mittelstufe I" },
      { "id" => 2, "grade_international" => nil }, { "id" => 3, "grade_international" => nil }
    ])

    expect([missing, broken_retry]).to all(have_attributes(grade_status: "failed", grade_source: nil, pedagogical_grade: "Grade 2"))
    expect(unknown).to have_attributes(grade_status: "not_applicable", grade_source: "llm")
    expect(found).to have_attributes(grade_status: "normalized", grade_source: "llm",
      pedagogical_grade: "Grade 5", pedagogical_grade_de: "Mittelstufe I")
  end

  it "moves an empty grade batch out of pending without single retries" do
    scores = create_list(:score, 2, composer_status: :normalized)
    expect(client).not_to receive(:chat_json)
    expect(client).to receive(:chat_json_array).once.and_return([])

    2.times { NormalizePedagogicalGradeJob.perform_now(backend: :lmstudio) }

    expect(scores.map(&:reload)).to all(have_attributes(grade_status: "failed", grade_source: nil))
  end
end
