# frozen_string_literal: true

require "rails_helper"

RSpec.describe GenerateSearchTextJob, type: :job do
  let(:client) { instance_double(LlmClient) }
  let(:metadata) { { "raw_title" => "Air", "instrument" => "Flöte" } }

  before { allow(LlmClient).to receive(:new).and_return(client) }

  def edition(**options)
    create(:score, :stretta, rag_status: :not_applicable, stretta_metadata: metadata, **options)
  end

  def generate(**options)
    described_class.perform_now(backend: :lmstudio, model: "local", limit: 1, **options)
  end

  it "limits Stretta batches to eligible editions and skips existing texts on replay" do
    create(:score, :smd, rag_status: :ready)
    edition(deleted_at: Time.current)
    edition(stretta_metadata: { raw_title: " " })
    edition(rag_status: :failed)
    reviewed = edition(search_text: "Editorial text")
    first = edition
    second = edition(rag_status: :ready)
    expect(client).to receive(:chat_json).twice.and_return("description" => "Air for flute.")

    generate(scope: "stretta")
    expect(first.reload).to be_rag_templated
    expect(second.reload).to be_rag_ready
    generate(scope: "stretta", limit: 10)
    expect(second.reload).to be_rag_templated
    expect(reviewed.reload.search_text).to eq("Editorial text")
  end

  it "never sends Stretta data in regular or forced priority runs" do
    edition(rag_status: :ready, instruments: "Guitar")
    edition(rag_status: :templated, instruments: "Guitar", search_text: "Existing")
    expect(client).not_to receive(:chat_json)
    generate
    generate(scope: "priority", force: true)
  end

  it "rejects unsafe generation options before calling a model" do
    edition
    expect(client).not_to receive(:chat_json)
    expect { generate(scope: "stretta", backend: nil) }.to raise_error(ArgumentError)
    expect { generate(scope: "stretta", limit: -1) }.to raise_error(ArgumentError)
    expect { generate(scope: "stretta", force: true) }.to raise_error(ArgumentError)
    expect { generate(scope: "streta") }.to raise_error(ArgumentError)
  end

  it "publishes the text despite an unrelated price change" do
    score = edition
    allow(client).to receive(:chat_json) do
      score.update!(price_eur: 20)
      { "description" => "Air for flute." }
    end
    generate(scope: "stretta")
    expect(score.reload).to have_attributes(search_text: "Air for flute.", price_eur: 20, rag_status: "templated")
    expect(SearchTextGenerator.new.fingerprint_status(score)).to eq(:current)
  end

  it "discards an answer if the scoring changed during generation" do
    score = edition
    expect(client).to receive(:chat_json) do
      score.update!(stretta_metadata: metadata.merge("instrument" => "Horn"))
      { "description" => "Air for flute." }
    end
    generate(scope: "stretta")
    expect(score.reload).to have_attributes(search_text: nil, rag_status: "not_applicable")
  end

  it "does not overwrite a concurrent editorial correction" do
    score = edition
    expect(client).to receive(:chat_json) do
      score.update!(search_text: "Editorial text")
      { "description" => "Air for flute." }
    end
    generate(scope: "stretta")
    expect(score.reload).to have_attributes(search_text: "Editorial text", search_text_fingerprint: nil)
  end

  it "preserves provenance on regeneration but not on manual edits" do
    score = create(:score, rag_status: :ready)
    text = "Suite for strings is a collection of dances for two violins, viola and cello. It includes an Air and a Gigue."
    revised = text.sub("Air", "Allemande")
    allow(client).to receive(:chat_json).and_return({ "description" => text }, { "description" => revised })
    generate
    generate(force: true)
    expect(score.reload.search_text).to eq(revised)
    expect(SearchTextGenerator.new.fingerprint_status(score)).to eq(:current)
    score.update!(search_text: "Manual replacement")
    expect(SearchTextGenerator.new.fingerprint_status(score.reload)).to eq(:unknown)
  end

  it "retains the prior text and fingerprint when regeneration fails" do
    score = create(:score, rag_status: :templated, search_text: "Earlier text", search_text_fingerprint: "old")
    expect(client).to receive(:chat_json).and_raise(LlmClient::Error, "unavailable")
    generate(force: true)
    expect(score.reload).to have_attributes(search_text: "Earlier text", search_text_fingerprint: "old", rag_status: "failed")
  end
end
