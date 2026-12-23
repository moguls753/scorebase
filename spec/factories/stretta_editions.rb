# frozen_string_literal: true

FactoryBot.define do
  factory :stretta_edition, parent: :score, traits: [:stretta] do
    transient do
      product_type { "physical" }
    end

    title { "Test Suite" }
    brand { "Example Press" }
    partner_slug { "test-suite-nr-#{external_id}" }
    stretta_metadata do
      { "raw_title" => title, "vendor" => brand, "order_no" => "TEST 42/01", "product_type" => product_type,
        "instrument" => "Trompete, Klavier", "itemtype" => "Partitur", "authors" => [{ "name" => composer }] }
    end
    group_key { Stretta::Grouping.key(stretta_metadata.deep_symbolize_keys.merge(title: title)) }
  end
end
