# frozen_string_literal: true

require "rails_helper"

RSpec.describe StrettaRefreshJob do
  let(:client) { Stretta::Client.new(batch_size: 1) }
  let(:endpoint) { Stretta::Client::ENDPOINT }

  it "refreshes prices and publisher metadata from the same response without touching unrelated metadata" do
    score = create(:score, :stretta, stretta_metadata: { content: "Old list", preview_pdfs: ["one.pdf"], ismn: "keep" })
    node = { handle: score.external_id, availableForSale: true, priceRange: { minVariantPrice: { amount: "15.00" } },
             texts: { value: { content: "New list" }.to_json }, previewPdfs: nil }
    request = stub_request(:post, endpoint).to_return(body: { data: { p0: node } }.to_json)
    stats = described_class.new.perform(client: client)

    expect(request).to have_been_requested.once
    expect(stats).to include(checked: 1, updated: 1, metadata_changed: 1)
    expect(score.reload.stretta_metadata).to eq("content" => "New list", "ismn" => "keep")
    expect(score.price_eur).to eq(15)
    travel_to(1.day.from_now) do
      expect { described_class.new.perform(client: client) }.not_to change { score.reload.updated_at }
    end
  end

  context "when writing a fetched batch" do
    let(:job) { described_class.new }
    let(:score) { create(:score, :stretta) }

    before do
      node = { handle: score.external_id, availableForSale: true, priceRange: { minVariantPrice: { amount: "19.00" } },
               texts: { value: { content: "New list" }.to_json }, previewPdfs: nil }
      stub_request(:post, endpoint).to_return(body: { data: { p0: node } }.to_json)
      allow(job).to receive(:sleep)
    end

    it "retries a rolled-back busy write without fetching or counting the batch twice" do
      attempts = 0
      allow(Score).to receive(:transaction).and_wrap_original do |transaction, **options, &write|
        transaction.call(**options) do
          write.call
          attempts += 1
          raise ActiveRecord::StatementTimeout, cause: SQLite3::BusyException.new if attempts == 1
        end
      end

      stats = job.perform(client: client)

      expect(a_request(:post, endpoint)).to have_been_made.once
      expect(stats).to include(checked: 1, updated: 1, unchanged: 0, metadata_changed: 1)
      expect(score.reload).to have_attributes(price_eur: 19, last_crawled_at: be_present)
    end

    it "raises after three busy attempts without rotating the score" do
      allow(Score).to receive(:transaction) { raise ActiveRecord::StatementTimeout, cause: SQLite3::BusyException.new }
      expect { job.perform(client: client) }.to raise_error(ActiveRecord::StatementTimeout)
      expect(Score).to have_received(:transaction).exactly(3).times
      expect(score.reload.last_crawled_at).to be_nil
    end

    it "does not retry unrelated timeouts" do
      allow(Score).to receive(:transaction).and_raise(ActiveRecord::StatementTimeout)
      expect { job.perform(client: client) }.to raise_error(ActiveRecord::StatementTimeout)
      expect(Score).to have_received(:transaction).once
    end
  end

  context "with an imported Stretta edition" do
    let(:texts) do
      { title: "Album", instrument: "Violine", itemtype: "Partitur", content: "Gigue",
        description: "First edition", authors: [{ role: "author", name: "A. Example" }] }
    end
    let(:node) do
      { handle: "42", vendor: "Example Press", availableForSale: true, texts: { value: texts.to_json },
        priceRange: { minVariantPrice: { amount: "10.00" } }, previewPdfs: nil }
    end
    let!(:score) do
      Stretta::Importer.new.import([Stretta::Product.from_graphql(node.deep_stringify_keys)])
      Score.find_by!(source: "stretta", external_id: "42")
    end

    def refresh(response)
      stub_request(:post, endpoint).to_return(body: { data: { p0: response } }.to_json)
      described_class.new.perform(client: client)
      score.reload
    end

    it "marks a generated text stale for new scoring, not a price change" do
      llm = instance_double(LlmClient, chat_json: { "description" => "Album for violin." })
      allow(LlmClient).to receive(:new).and_return(llm)
      GenerateSearchTextJob.perform_now(scope: "stretta", limit: 1, backend: :lmstudio, model: "local")
      checker = SearchTextGenerator.new

      refresh(node.merge(priceRange: { minVariantPrice: { amount: "12.00" } }))
      expect(score.price_eur).to eq(12)
      expect(checker.fingerprint_status(score)).to eq(:current)

      refresh(node.merge(texts: { value: texts.merge(instrument: "Viola").to_json }))
      expect(checker.fingerprint_status(score)).to eq(:stale)
      expect(score.search_text).to eq("Album for violin.")
    end

    it "replaces the edition's notes and credits without touching curated fields" do
      score.update!(composer: "Edited", group_key: "hand-set")
      refresh(node.merge(texts: { value: { title: "New album", instrument: "Orgel" }.to_json }))
      expect(score.stretta_metadata).to include("raw_title" => "New album", "instrument" => "Orgel")
      expect(score.stretta_metadata.slice("description", "content", "authors")).to be_empty
      expect(score).to have_attributes(composer: "Edited", group_key: "hand-set")
    end

    it "refreshes the raw scoring without reassigning the voicing or hub" do
      score.update!(voicing: "SATB", smd_category: "SATB Choir")
      raw = "Frauenchor (SA) a cappella"
      refresh(node.merge(texts: { value: texts.merge(instrument: raw).to_json }))
      expect(score.stretta_metadata["instrument"]).to eq(raw)
      expect(score).to have_attributes(voicing: "SATB", smd_category: "SATB Choir", instruments: "Violin")
    end

    it "keeps omitted GraphQL fields but clears explicitly removed values" do
      refresh(node.except(:vendor))
      expect(score.stretta_metadata["vendor"]).to eq("Example Press")
      refresh(node.merge(vendor: nil))
      expect(score.stretta_metadata).not_to have_key("vendor")
    end

    it "patches the minimum and tiers independently and clears only explicitly removed values" do
      original = score.stretta_metadata
      tiers = [{ "amount" => 20, "price" => "0.99" }]
      refresh(node.merge(minQuantity: { value: "10" }, bulkPrices: { value: tiers.to_json }))
      expect(score.stretta_metadata).to eq(original.merge("minquantity" => "10", "bulk_prices" => tiers))

      refresh(node.merge(minQuantity: { value: "20" }))
      expect(score.stretta_metadata).to eq(original.merge("minquantity" => "20", "bulk_prices" => tiers))
      replacement = [{ "amount" => 15, "price" => 0.95 }]
      refresh(node.merge(bulkPrices: { value: replacement.to_json }))
      expect(score.stretta_metadata).to eq(original.merge("minquantity" => "20", "bulk_prices" => replacement))
      expect { refresh(node) }.not_to change { score.stretta_metadata }

      refresh(node.merge(bulkPrices: { value: "[]" }))
      expect(score.stretta_metadata).to eq(original.merge("minquantity" => "20"))
      refresh(node.merge(minQuantity: nil))
      expect(score.stretta_metadata).to eq(original)
    end

    it "does not change sitemap freshness on an identical refresh or re-import" do
      updated = node.merge(ismn: { value: "new-identifier" }, minQuantity: { value: "20" },
                           bulkPrices: { value: [{ amount: 20, price: 0.99 }].to_json })
      refresh(updated)
      product = Stretta::Product.from_graphql(updated.deep_stringify_keys)
      travel_to(1.day.from_now) do
        expect { refresh(updated) }.not_to change { score.updated_at }
        expect { Stretta::Importer.new.import([product]) }.not_to change { score.reload.updated_at }
      end
    end
  end

  it "rotates confirmed misses but leaves failed batches eligible for the next refresh" do
    failed = create(:score, :stretta, stretta_metadata: { description: "keep" })
    missing = create(:score, :stretta)
    stub_request(:post, endpoint).to_return(body: { data: { p0: nil } }.to_json)
    stub_request(:post, endpoint).with { |req| JSON.parse(req.body)["query"].include?(failed.external_id.to_json) }
                                 .to_return(body: { data: { p0: nil }, errors: [{ message: "throttled" }] }.to_json)
    allow(client).to receive(:sleep)

    stats = described_class.new.perform(client: client)
    expect(stats).to include(checked: 0, missing: 1, failed: 1, metadata_changed: 0)
    expect(failed.reload).to have_attributes(stretta_metadata: { "description" => "keep" }, last_crawled_at: nil)
    expect(missing.reload.last_crawled_at).to be_present
  end
end
