# frozen_string_literal: true

require "rails_helper"

RSpec.describe Stretta::FormatPartner do
  let!(:printed) { create(:stretta_edition) }
  let!(:download) { create(:stretta_edition, product_type: "dl_marcreift") }

  def expect_no_pair
    expect(described_class.for(printed)&.alternative).to be_nil
    expect(described_class.for(download)&.alternative).to be_nil
  end

  def update_edition(score, **fields)
    metadata = score.stretta_metadata.merge(fields.stringify_keys)
    product = metadata.deep_symbolize_keys.merge(title: metadata.fetch("raw_title"))
    score.update!(title: product[:title], group_key: Stretta::Grouping.key(product), stretta_metadata: metadata)
  end

  it "rebuilds the opposite key even when publisher metadata contains a separator" do
    paper = create(:stretta_edition, brand: "Press A | B")
    file = create(:stretta_edition, brand: paper.brand, product_type: "dl_marcreift")
    expect(described_class.for(paper).alternative).to eq(file)
    expect(described_class.for(file).alternative).to eq(paper)
  end

  %i[raw_title subtitle].each do |field|
    it "distinguishes accidentals lost from the grouped #{field}" do
      update_edition(printed, field => "Suite in F")
      update_edition(download, field => "Suite in F♯")
      expect_no_pair
    end
  end

  it "distinguishes a changed credit name even when its slug is unchanged" do
    update_edition(printed, authors: [{ role: "author", name: "Duo F", slug: "duo-f" }])
    update_edition(download, authors: [{ role: "author", name: "Duo F♭", slug: "duo-f" }])
    expect_no_pair
  end

  it "ignores credit order and title capitalization, but not swapped roles" do
    composer = { role: "author", name: "A Composer" }
    arranger = { role: "arranger", name: "An Arranger" }
    update_edition(printed, authors: [composer, arranger])
    update_edition(download, raw_title: "Test suite", authors: [arranger, composer])
    expect(described_class.for(printed).alternative).to eq(download)
    expect(described_class.for(download).alternative).to eq(printed)

    update_edition(download, authors: [arranger.merge(role: "author"), composer.merge(role: "arranger")])
    expect_no_pair
  end

  it "pairs both ways even when the publisher has no order stem" do
    expect(printed.group_key).to end_with("|print|")
    expect(download.group_key).to end_with("|download|")
    expect(described_class.for(printed)).to have_attributes(format: "print", alternative: download)
    expect(described_class.for(download)).to have_attributes(format: "download", alternative: printed)
  end

  it "keeps the publisher stem but requires the complete order number, including the component suffix" do
    paper = create(:stretta_edition, brand: "Editions Marc Reift")
    file = create(:stretta_edition, brand: paper.brand, product_type: "dl_marcreift")
    expect(file.group_key).to end_with("|download|TEST42")
    expect(described_class.for(paper).alternative).to eq(file)

    file.update!(stretta_metadata: file.stretta_metadata.merge("order_no" => "TEST 42/02"))
    expect(described_class.for(paper).alternative).to be_nil
    expect(described_class.for(file).alternative).to be_nil
  end

  it "does not infer a format from a group key, a dl_ prefix or another source" do
    [nil, "unknown", "dl_unverified"].each do |type|
      download.update!(stretta_metadata: download.stretta_metadata.merge("product_type" => type))
      expect(described_class.for(download)).to be_nil
      expect(described_class.for(printed).alternative).to be_nil
    end
    expect(described_class.for(build(:score, :smd, stretta_metadata: printed.stretta_metadata))).to be_nil
  end

  it "accepts a descriptive slug without a suffix and checks only the final product number" do
    printed.update!(partner_slug: "x-nr-2-for-piano")
    download.update!(partner_slug: "suite-nr-2-nr-#{download.external_id}")
    expect(described_class.for(printed).alternative).to eq(download)
    expect(described_class.for(download).alternative).to eq(printed)
  end

  ["x-nr-", "nr-", ""].each do |prefix|
    it "rejects an ID-only slug (#{prefix}<id>) in both directions even for the correct ID" do
      download.update!(partner_slug: "#{prefix}#{download.external_id}")
      expect_no_pair
    end
  end

  it "rejects a descriptive slug ending in the other edition's ID in both directions" do
    printed.update!(partner_slug: "print-nr-#{download.external_id}")
    expect_no_pair
  end

  it "rejects a shared Stretta slug in both directions even after a refresh" do
    printed.update!(partner_slug: "test-suite")
    expect(described_class.for(printed).alternative).to eq(download)
    Score.find(download.id).update!(partner_slug: printed.partner_slug)
    expect_no_pair
  end

  it "rejects a second eligible match on either side, not just in the forward search" do
    second_print = create(:stretta_edition)
    expect_no_pair
    expect(described_class.for(second_print).alternative).to be_nil
  end

  it "does not resolve an ambiguous download by picking the only valid slug" do
    create(:stretta_edition, product_type: "dl_marcreift", partner_slug: nil)
    expect_no_pair
  end

  it "checks both groups in one query, ignoring other parts and unavailable rows" do
    create(:stretta_edition, stretta_metadata: printed.stretta_metadata.merge("itemtype" => "Einzelstimme"))
    create(:stretta_edition, product_type: "dl_marcreift", available_for_sale: false)

    queries = []
    capture = ->(*args) { queries << args.last[:sql] if args.last[:sql].include?('FROM "scores"') }
    ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
      expect(described_class.for(printed).alternative).to eq(download)
    end
    expect(queries.size).to eq(1)
    expect(described_class.for(download).alternative).to eq(printed)
  end

  it "does not fall back to a shared work key or trust a stale delivery segment" do
    printed.update!(work_key: "suite|example")
    download.update!(work_key: printed.work_key, group_key: nil)
    expect_no_pair
    download.update!(group_key: printed.group_key)
    expect_no_pair
  end

  %w[vendor order_no instrument itemtype].each do |field|
    it "requires a nonblank #{field} even when the two values agree" do
      [printed, download].each do |score|
        score.update!(stretta_metadata: score.stretta_metadata.merge(field => " "))
      end
      expect_no_pair
    end
  end

  {
    "order_no" => "TEST 42/02", "instrument" => "Trompete / Klavier", "itemtype" => "Einzelstimme",
    "vendor" => "Other Press", "raw_title" => "Other Suite", "subtitle" => "A new arrangement",
    "authors" => [{ "name" => "Another Composer" }], "product_type" => "physical"
  }.each do |field, value|
    it "rejects a changed #{field} even if the group keys still match" do
      download.update!(stretta_metadata: download.stretta_metadata.merge(field => value))
      expect_no_pair
    end
  end

  it "rejects shared placeholders instead of treating them as order numbers" do
    ["N/A", "-", [42]].each do |placeholder|
      [printed, download].each do |score|
        score.update!(stretta_metadata: score.stretta_metadata.merge("order_no" => placeholder))
      end
      expect_no_pair
    end
  end

  it "does not link stale keys even if both sides' credits changed together" do
    [printed, download].each do |score|
      score.update!(stretta_metadata: score.stretta_metadata.merge("authors" => [{ "slug" => "new-arranger" }]))
    end
    expect_no_pair
  end

  it "fails closed on malformed or missing metadata" do
    download.update!(stretta_metadata: download.stretta_metadata.merge("authors" => ["unstructured"]))
    expect_no_pair
    download.update!(stretta_metadata: nil)
    expect_no_pair
  end

  [ { available_for_sale: false }, { available_for_sale: nil }, { price_eur: nil }, { price_eur: 0 },
    { price_eur: -1 }, { external_id: nil }, { external_id: "not-numeric" },
    { partner_slug: nil }, { partner_slug: "unsafe/path" } ].each do |attributes|
    it "excludes an invalid target (#{attributes.inspect}) in both directions" do
      download.update!(attributes)
      expect_no_pair
    end
  end

  it "does not substitute a first tier for a missing base price" do
    prices = [{ "amount" => 1, "price" => 2 }]
    printed.update!(price_eur: nil, stretta_metadata: printed.stretta_metadata.merge("bulk_prices" => prices))
    expect_no_pair
  end

  [nil, "1"].each do |minimum|
    it "rejects a conflicting first tier in both directions with minimum #{minimum.inspect}" do
      prices = [2, 2.5].map { |price| { "amount" => 1, "price" => price } }
      printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => minimum, "bulk_prices" => prices).compact)
      expect_no_pair
    end
  end

  it "rejects a conflicting effective tier in either direction" do
    tiers = [{ "amount" => 3, "price" => 2 }, { "amount" => "3", "price" => 2.5 }]
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => "4", "bulk_prices" => tiers))
    expect_no_pair
  end

  [[3], {}, true, "3x", 0, -1, 1.5].each do |invalid|
    it "does not quote a base price when the minimum is #{invalid.inspect}" do
      printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => invalid))
      expect_no_pair
    end
  end

  it "excludes suppressed and deleted rows" do
    download.update!(duplicate_of: create(:score))
    expect_no_pair
    download.update!(duplicate_of: nil, deleted_at: Time.current)
    expect_no_pair
  end
end
