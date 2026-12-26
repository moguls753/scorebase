# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Partner editions on a free score", type: :request do
  let(:free) { create(:score, :pdmx) }

  def match_edition(edition, rank)
    if edition.smd?
      ScoreSmdMatch.create!(score: free, smd_score: edition, rank: rank)
    else
      ScoreStrettaMatch.create!(score: free, stretta_score: edition, rank: rank)
    end
  end

  def free_page(locale)
    get score_path(id: free.id, locale: locale)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def expect_internal_links_only(locale, editions)
    editions.group_by(&:source).each_value do |rows|
      rows.each.with_index(1) { |edition, rank| match_edition(edition, rank) }
    end
    cards = free_page(locale).css(".pro-editions-card")
    expect(cards.css('[data-controller="buy-redirect"], .pro-editions__buy, .pro-editions__item-price')).to be_empty
    expect(cards.text).not_to match(/[$€]/)
    expect(cards.css(".pro-editions__hero-title, .pro-editions__item-link").map { |link| link["href"] }).to eq(
      editions.map { |edition| score_path(id: edition.id, locale: locale) }
    )
  end

  [nil, :de].each do |locale|
    context "in #{locale || :en}" do
      it "quotes the effective minimum basket, not the list price, on the hero and list links" do
        prices = [{ amount: 10, price: "1.195" }, { amount: 15, price: 0.9 }, { amount: 15, price: 0.8 }]
        editions = [12, 14].map.with_index(1) do |quantity, rank|
          edition = create(:score, :stretta, price_eur: 1.99, available_for_sale: nil,
                           stretta_metadata: { minquantity: quantity, bulk_prices: prices })
          match_edition(edition, rank)
          edition
        end
        page = free_page(locale)
        card = page.css(".pro-editions-card").sole
        expect(card.text).not_to match(/1[.,]99|digital|printed|gedruckt/i)
        expect(card.css(".dl-hint--warn, .dl-tiers")).to be_empty
        links = card.css('[data-controller="buy-redirect"]')
        expect(links.map { |link| link["data-buy-redirect-placement-value"] }).to eq(%w[edition_hero edition_list])
        totals = locale ? ["14,40 € gesamt", "16,80 € gesamt"] : ["€14.40 total", "€16.80 total"]
        links.each_with_index do |link, index|
          edition = editions[index]
          quantity = edition.stretta_metadata.fetch("minquantity")
          minimum = locale ? "Mind. #{quantity} Stück" : "Min. #{quantity} copies"
          expect(link.text.squish).to include(totals[index], minimum)
          expect(link["aria-label"]).to include(totals[index], minimum)
          expect(link["data-buy-redirect-score-id-value"]).to eq(edition.id.to_s)
          expect(link["data-buy-redirect-page-score-id-value"]).to eq(free.id.to_s)
          expect(link["data-buy-redirect-event-value"]).to eq("Stretta click")
          expect(URI(link["data-buy-redirect-url-value"]).path).to eq("/go/stretta/#{edition.external_id}")
        end
      end

      [
        [:smd, :price_usd, "SMD click", locale ? "Auf SMD ansehen" : "View on SMD"],
        [:stretta, :price_eur, "Stretta click", locale ? "Bei Stretta ansehen" : "View on Stretta"]
      ].each do |source, column, event, label|
        [nil, 0, -1].each do |price|
          it "keeps tracked #{source} hero and list links neutral for a #{price.inspect} base price" do
            editions = create_list(:score, 2, source, column => price, available_for_sale: nil)
            editions.each.with_index(1) { |edition, rank| match_edition(edition, rank) }
            links = free_page(locale).css(".pro-editions__buy, .pro-editions__item-price")
            expect(links.map { |link| link["data-buy-redirect-placement-value"] }).to eq(%w[edition_hero edition_list])
            links.each_with_index do |link, index|
              edition = editions[index]
              expect(link.text.squish).to eq(label)
              expect(URI(link["data-buy-redirect-url-value"]).path).to eq("/go/#{source}/#{edition.external_id}")
              expect(link.to_h).to include(
                "href" => "#", "aria-label" => label,
                "data-controller" => "buy-redirect", "data-action" => "click->buy-redirect#go",
                "data-buy-redirect-score-id-value" => edition.id.to_s,
                "data-buy-redirect-page-score-id-value" => free.id.to_s,
                "data-buy-redirect-event-value" => event
              )
            end
          end
        end
      end

      it "keeps the chosen partner link when equally fitting editions share a title" do
        free.update!(instruments: "Piano")
        smd = create(:score, :smd, title: free.title, main_instrument: "Piano", price_usd: 0)
        stretta = create(:score, :stretta, title: free.title, instruments: "Piano", price_eur: 1.35)
        match_edition(smd, 1)
        match_edition(stretta, 1)

        card = free_page(locale).css(".pro-editions-card").sole
        link = card.css('[data-controller="buy-redirect"]').sole
        expect(link["data-buy-redirect-score-id-value"]).to eq((locale ? stretta : smd).id.to_s)
        expect(link.text.squish).to eq(locale ? "Bei Stretta kaufen — 1,35 €" : "View on SMD")
      end

      it "keeps one-copy tiers and unpriced partner links distinct from free downloads" do
        tier = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { bulk_prices: [{ amount: 1, price: 0.99 }] })
        match_edition(create(:score, :stretta, price_eur: nil), 1)
        match_edition(tier, 2)
        match_edition(create(:score, :smd), 1)
        match_edition(create(:score, :smd, price_usd: nil), 2)
        page = free_page(locale)
        expect(page.css(".pro-editions__trust").text).not_to match(/licen|lizenz|pdf|digital|print|gedruckt/i)
        expect(page.css(".pro-editions__buy").map { |link| link.text.strip }).to eq(
          locale ? ["Bei SMD kaufen — $7.19", "Bei Stretta ansehen"] : ["Buy on SMD — $7.19", "View on Stretta"]
        )
        smd, stretta = page.css(".pro-editions__item-price")
        expect(smd.text.strip).to eq(locale ? "Auf SMD ansehen" : "View on SMD")
        price = locale ? "0,99 €" : "€0.99"
        expect(stretta.text.strip).to eq(price)
        expect(stretta["aria-label"]).to end_with(price)
        expect(page.css(".dl-btn--buy")).to be_empty
        expect(page.css('.dl-btn[href*="/file/pdf"]').size).to eq(2)
      end

      it "keeps only internal edition navigation for invalid targets and delisted editions" do
        expect_internal_links_only(locale, [
          create(:score, :smd, external_id: "invalid"),
          create(:score, :smd, available_for_sale: false),
          create(:score, :smd, price_usd: 0, available_for_sale: false),
          create(:score, :stretta, partner_slug: "other-nr-42"),
          create(:score, :stretta, price_eur: -1, partner_slug: "x-nr-42"),
          create(:score, :stretta, available_for_sale: false)
        ])
      end

      it "refers ambiguous orders to the edition page instead of advertising the list price" do
        expect_internal_links_only(locale, [
          create(:score, :stretta, stretta_metadata: { minquantity: "3x" }),
          create(:score, :stretta, stretta_metadata: { minquantity: "3x", bulk_prices: [{ amount: 1, price: 1 }] }),
          create(:score, :stretta, stretta_metadata: { minquantity: 3, bulk_prices: [{ amount: 2, price: 1 }, { amount: 2, price: 2 }] })
        ])
      end
    end
  end
end
