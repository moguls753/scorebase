require "rails_helper"

RSpec.describe "Score download actions", type: :request do
  def score_page(score, locale)
    get score_path(id: score.id, locale: (:de if locale == :de))
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def product_for(page)
    data = page.css('script[type="application/ld+json"]').map { |script| JSON.parse(script.text) }
    data.select { |entry| entry["@type"] == "Product" }.sole
  end

  def offer_for(page)
    product_for(page).fetch("offers")
  end

  def each_placement(page)
    { "mobile" => ".score-mobile-downloads", "sidebar" => ".score-downloads-card" }.each do |placement, selector|
      expect(page.css(selector).size).to eq(1)
      yield page.at_css(selector), placement
    end
  end

  [6.5, "6.5", "6x", true, {}].each do |quantity|
    it "does not turn a #{quantity.inspect} minimum into an order" do
      score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => quantity, "bulk_prices" => "invalid" })
      page = score_page(score, :en)
      expect(product_for(page)).not_to have_key("offers")
      each_placement(page) do |area|
        expect(area.at_css(".dl-btn--buy").text.strip).to eq("Buy on Stretta — €1.35")
        expect(area.css(".dl-hint--warn, .dl-tiers")).to be_empty
      end
    end
  end

  it "does not infer a tier price from an invalid minimum" do
    prices = [{ "amount" => 1, "price" => 0.99 }, { "amount" => 6, "price" => 0.85 }]
    score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => "6x", "bulk_prices" => prices })
    page = score_page(score, :en)

    expect(product_for(page)).not_to have_key("offers")
    expect(page.css(".score-fact-price, .dl-tiers, .dl-hint--warn")).to be_empty
    each_placement(page) do |area|
      expect(area.at_css(".dl-btn--buy").text.strip).to eq("View on Stretta")
    end
  end

  [nil, { value: "" }].each do |bulk_prices|
    it "uses the refreshed base price when Stretta sends bulkPrices: #{bulk_prices.inspect} but omits the minimum" do
      metadata = { "minquantity" => "20", "bulk_prices" => [{ "amount" => 20, "price" => "0.99" }] }
      score = create(:score, :stretta, price_eur: 0.99, stretta_metadata: metadata)
      before_refresh = score_page(score, :de)
      expect(offer_for(before_refresh)).to include("price" => "0.99", "eligibleQuantity" => include("minValue" => 20))
      each_placement(before_refresh) do |area|
        expect(area.at_css(".dl-btn--buy").text.strip).to eq("Bei Stretta kaufen — 19,80 € gesamt")
      end

      node = { handle: score.external_id, availableForSale: true, priceRange: { minVariantPrice: { amount: "1.10" } },
               texts: nil, previewPdfs: nil, bulkPrices: bulk_prices }
      request = stub_request(:post, Stretta::Client::ENDPOINT).to_return(body: { data: { p0: node } }.to_json)

      StrettaRefreshJob.new.perform
      page = score_page(score, :de)

      expect(request).to have_been_requested.once
      expect(score.reload.stretta_metadata).to eq("minquantity" => "20")
      expect(offer_for(page)).to include("price" => "1.10", "eligibleQuantity" => include("minValue" => 20))
      expect(page.at_css(".score-fact-price").text.strip).to eq("1,10 €")
      each_placement(page) do |area|
        expect(area.at_css(".dl-btn--buy").text.strip).to eq("Bei Stretta kaufen — 22,00 € gesamt")
        expect(area.at_css(".dl-hint--warn").text.strip).to eq("Mind. 20 Stück à 1,10 €")
        expect(area.css(".dl-tiers")).to be_empty
      end
    end
  end

  { "1.19" => [], "1.20" => [], "1.21" => ["1,21 €"] }.each do |original, struck_prices|
    it "compares the €#{original} original price with the effective €1.20 tier" do
      metadata = { "minquantity" => "20", "bulk_prices" => [{ "amount" => 20, "price" => "1.20" }] }
      score = create(:score, :stretta, price_eur: 0.99, original_price_eur: original, stretta_metadata: metadata)
      fact = score_page(score, :de).at_css(".score-fact-price")
      expect(fact.text.strip).to start_with("1,20 €")
      expect(fact.css("s").map(&:text)).to eq(struck_prices)
    end
  end

  [[:smd, { external_id: nil }], [:smd, { external_id: "not-numeric" }], [:smd, { available_for_sale: false }],
   [:stretta, { available_for_sale: false }], [:stretta, { external_id: "bad", partner_slug: "suite" }],
   [:stretta, { partner_slug: nil }], [:stretta, { partner_slug: "unsafe/path" }],
   [:stretta, { partner_slug: "other-nr-93" }], [:stretta, { partner_slug: "42" }],
   [:stretta, { partner_slug: "nr-42" }], [:stretta, { partner_slug: "x-nr-42" }]].each do |source, change|
    it "does not advertise a purchase for #{source} with #{change.inspect}" do
      score = create(:score, source, **{ external_id: "42", partner_slug: "suite-nr-42" }.merge(change))
      %i[en de].each do |locale|
        page = score_page(score, locale)
        product = product_for(page)
        expect(product).not_to have_key("offers")
        expect(product).not_to have_key("isAccessibleForFree")
        expect(page.css(".score-mobile-downloads, .score-downloads-card, [data-buy-redirect-url-value], .score-fact-price")).to be_empty
        expect(page.at_css('meta[name="description"]')["content"]).to eq(product["description"])
        expect(product["description"]).not_to match(/free|kostenlos|available|verfügbar|bestellbar|kaufen|buy|view on|ansehen/i)
      end
    end
  end

  %w[suite x-nr-2-for-piano suite-nr-2-nr-42].each do |slug|
    it "keeps the local buy path and the current edition's offer for the stored slug #{slug}" do
      score = create(:score, :stretta, external_id: "42", partner_slug: slug)
      page = score_page(score, :en)
      expect(offer_for(page)).to include("priceCurrency" => "EUR", "availability" => "https://schema.org/InStock",
                                        "url" => score_url(score, host: "www.example.com"))
      each_placement(page) do |area|
        expect(area.at_css(".dl-btn--buy")["data-buy-redirect-url-value"]).to eq("/go/stretta/42")
      end
      get "/go/stretta/42", headers: { "HTTP_REFERER" => offer_for(page)["url"] }
      expect(response).to have_http_status(:found)
      expect(URI(response.location).path).to eq("/#{slug}.html")
    end
  end

  %i[en de].each do |locale|
    context "in #{locale}" do
      let(:tiers) { [{ "amount" => 12, "price" => "1.05" }] }
      let(:metadata) { { "minquantity" => "6", "bulk_prices" => tiers } }
      let(:buy_label) { locale == :de ? "Bei Stretta kaufen — 1,35 €" : "Buy on Stretta — €1.35" }

      it "puts the total on one tracked link per placement and associates the visible order conditions" do
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: metadata)
        page = score_page(score, locale)
        notice = locale == :de ? "Mind. 6 Stück à 1,35 €" : "Min. 6 copies at €1.35 each"
        label = locale == :de ? "Bei Stretta kaufen — 8,10 € gesamt" : "Buy on Stretta — €8.10 total"

        fact = page.at_css(".score-fact-price")
        expect(fact.text.strip).to eq(locale == :de ? "1,35 €" : "€1.35")
        expect(fact.parent.at_css(".score-fact-label").text).to eq(locale == :de ? "Stückpreis" : "Price per copy")
        expect(offer_for(page)).to include("price" => "1.35", "eligibleQuantity" => include("minValue" => 6, "maxValue" => 11, "unitCode" => "EA"))
        each_placement(page) do |area, placement|
          expect(area.css("details .dl-btn--buy, details .dl-hint")).to be_empty
          expect(area.css("details:not([open]) .dl-bulk td").map(&:text)).to eq([locale == :de ? "1,05 €" : "€1.05"])
          expect(area.css(".dl-hint:not(.dl-hint--warn)").size).to eq(placement == "sidebar" ? 1 : 0)
          link = area.css("a").sole
          hint = area.css(".dl-hint--warn").sole
          expect(hint.text.strip).to eq(notice)
          expect(page.css("##{hint['id']}").size).to eq(1)
          expect(link.text.strip).to eq(label)
          expect(link.to_h).to include(
            "href" => "#", "aria-label" => label, "aria-describedby" => hint["id"],
            "data-controller" => "buy-redirect", "data-action" => "click->buy-redirect#go",
            "data-buy-redirect-url-value" => stretta_redirect_path(id: score.external_id),
            "data-buy-redirect-placement-value" => placement,
            "data-buy-redirect-score-id-value" => score.id.to_s,
            "data-buy-redirect-page-score-id-value" => score.id.to_s,
            "data-buy-redirect-event-value" => "Stretta click"
          )
        end
      end

      it "accepts whole JSON numbers for the minimum and the tier starting there" do
        prices = [{ "amount" => 12.0, "price" => "1.05" }]
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => 12.0, "bulk_prices" => prices })
        page = score_page(score, locale)
        price = locale == :de ? "1,05 €" : "€1.05"
        label = locale == :de ? "Bei Stretta kaufen — 12,60 € gesamt" : "Buy on Stretta — €12.60 total"
        notice = locale == :de ? "Mind. 12 Stück à 1,05 €" : "Min. 12 copies at €1.05 each"

        each_placement(page) do |area|
          link = area.at_css(".dl-btn--buy")
          expect(link.text.strip).to eq(label)
          expect(link["aria-label"]).to eq(label)
          expect(area.at_css(".dl-hint--warn").text.strip).to eq(notice)
          expect(area.at_css(".dl-bulk td").text).to eq(price)
        end
        expect(page.at_css(".score-fact-price").text.strip).to eq(price)
        expect(offer_for(page)).to include(
          "price" => "1.05", "priceCurrency" => "EUR", "eligibleQuantity" => include("minValue" => 12)
        )
      end

      it "uses the highest valid threshold below the minimum, regardless of tier order" do
        prices = [
          { "amount" => "10", "price" => 0.29 },
          { "amount" => 20, "price" => 0.19 },
          { "amount" => 5, "price" => 1 },
          { "amount" => 13, "price" => "invalid" },
          { "amount" => 12, "price" => 0 },
          { "amount" => 12, "price" => "0.001" },
          { "amount" => 11, "price" => "NaN" },
          { "amount" => 11, "price" => "Infinity" },
          { "amount" => 11, "price" => -1 },
          { "amount" => 12.5, "price" => 0.20 },
          { "amount" => "11x", "price" => 0.25 },
          nil, false, "invalid", {}
        ]
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => 13, "bulk_prices" => prices })
        page = score_page(score, locale)
        price = locale == :de ? "0,29 €" : "€0.29"
        notice = locale == :de ? "Mind. 13 Stück à 0,29 €" : "Min. 13 copies at €0.29 each"

        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text.strip).to end_with(locale == :de ? "3,77 € gesamt" : "€3.77 total")
          expect(area.at_css(".dl-hint--warn").text.strip).to eq(notice)
          expect(area.css(".dl-bulk td").map(&:text)).to eq(locale == :de ? ["1,00 €", price, "0,19 €"] : ["€1.00", price, "€0.19"])
        end
        expect(page.at_css(".score-fact-price").text.strip).to eq(price)
        expect(offer_for(page)).to include("price" => "0.29", "eligibleQuantity" => include("minValue" => 13))
      end

      it "rounds per copy before deduplicating tiers and calculating the total" do
        prices = [{ "amount" => "20", "price" => "0.985" }, { "amount" => 20, "price" => 0.99 }]
        score = create(:score, :stretta, price_eur: 1.25, stretta_metadata: { "minquantity" => "20", "bulk_prices" => prices })
        page = score_page(score, locale)
        expect(offer_for(page)["price"]).to eq("0.99")
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text).to include(locale == :de ? "19,80 € gesamt" : "€19.80 total")
          expect(area.css(".dl-bulk td").map(&:text)).to eq([locale == :de ? "0,99 €" : "€0.99"])
        end
      end

      it "keeps the minimum but quotes no price when the highest applicable tier conflicts in either order" do
        prices = [
          { "amount" => 5, "price" => 1.2 },
          { "amount" => 10, "price" => 0.99 },
          { "amount" => 10.0, "price" => "0.99" },
          { "amount" => "10", "price" => 1.05 }
        ]
        [prices, prices.reverse].each do |rows|
          score = create(:score, :stretta, price_eur: 1.35, original_price_eur: 1.50,
                         stretta_metadata: { "minquantity" => 12, "bulk_prices" => rows })
          page = score_page(score, locale)
          expect(page.css(".score-fact-price, .dl-tiers")).to be_empty
          expect(product_for(page)).not_to have_key("offers")
          expect(product_for(page)).not_to have_key("isAccessibleForFree")
          each_placement(page) do |area|
            link = area.css(".dl-btn--buy").sole
            expect(link.text.strip).to eq(locale == :de ? "Bei Stretta ansehen" : "View on Stretta")
            expect(link["data-buy-redirect-url-value"]).to eq(stretta_redirect_path(id: score.external_id))
            expect(link["aria-label"]).to eq(link.text.strip)
            expect(area.at_css("##{link['aria-describedby']}").text.strip).to eq(locale == :de ? "Mind. 12 Stück" : "Min. 12 copies")
          end
        end
      end

      it "bounds the effective tier at a conflict and resumes only at the next unambiguous threshold" do
        prices = tiers + [5, 15].flat_map { |amount| [0.8, 0.9].map { |price| { "amount" => amount, "price" => price } } }
        prices.unshift("amount" => 20, "price" => 0.75)
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => 12, "bulk_prices" => prices })
        page = score_page(score, locale)
        expect(offer_for(page)).to include("price" => "1.05", "eligibleQuantity" => include("minValue" => 12, "maxValue" => 14))
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text).to include(locale == :de ? "12,60 € gesamt" : "€12.60 total")
          expect(area.at_css(".dl-hint--warn").text.strip).to eq(locale == :de ? "Mind. 12 Stück" : "Min. 12 copies")
          rows = area.css(".dl-bulk tbody tr").map { |row| row.text.squish }
          expect(rows).to eq(locale == :de ? ["12–14 Stück 1,05 €", "ab 20 Stück 0,75 €"] : ["12–14 copies €1.05", "from 20 copies €0.75"])
        end
      end

      it "starts the bounded price at the order minimum even when the tier starts earlier" do
        prices = [{ "amount" => 10, "price" => 1.05 }, { "amount" => 13, "price" => 0.8 }, { "amount" => 13, "price" => 0.9 }]
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => 12, "bulk_prices" => prices })
        page = score_page(score, locale)
        expect(offer_for(page)).to include("price" => "1.05", "eligibleQuantity" => include("minValue" => 12, "maxValue" => 12))
        each_placement(page) do |area|
          expect(area.at_css(".dl-bulk tbody").text.squish).to eq(locale == :de ? "12 Stück 1,05 €" : "12 copies €1.05")
        end
      end

      it "formats a four-digit basket without requiring volume prices" do
        score = create(:score, :stretta, price_eur: 82.46, stretta_metadata: { "minquantity" => 20 })
        each_placement(score_page(score, locale)) do |area|
          expect(area.at_css(".dl-btn--buy").text).to include(locale == :de ? "1.649,20 € gesamt" : "€1,649.20 total")
          expect(area.css(".dl-tiers")).to be_empty
        end
      end

      it "collapses volume pricing in a native disclosure even without a minimum" do
        score = create(:score, :stretta, stretta_metadata: { "bulk_prices" => tiers })
        each_placement(score_page(score, locale)) do |area|
          expect(area.css(".dl-hint--warn")).to be_empty
          details = area.css("details:not([open])").sole
          expect(details.at_css("summary").text).to include(locale == :de ? "Staffelpreise anzeigen" : "Show volume pricing")
          expect(details.at_css("summary").text).to include(locale == :de ? "Staffelpreise ausblenden" : "Hide volume pricing")
          expect(details.at_css("caption").text).to eq(locale == :de ? "Staffelpreise" : "Volume pricing")
          expect(details.css("th[scope=col]").map(&:text)).to eq(locale == :de ? ["Menge", "Stückpreis"] : ["Quantity", "Price per copy"])
          expect(details.at_css("th[scope=row]").text).to eq(locale == :de ? "ab 12 Stück" : "from 12 copies")
        end
      end

      [nil, "1"].each do |minimum|
        it "prices one copy at its tier without adding a #{minimum.inspect} minimum" do
          prices = [{ "amount" => 1, "price" => 0.99 }]
          score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => minimum, "bulk_prices" => prices }.compact)
          page = score_page(score, locale)
          price = locale == :de ? "0,99 €" : "€0.99"
          expect(page.at_css(".score-fact-price").text.strip).to eq(price)
          expect(offer_for(page)["price"]).to eq("0.99")
          expect(offer_for(page)).not_to have_key("eligibleQuantity")
          each_placement(page) do |area|
            expect(area.at_css(".dl-btn--buy").text.strip).to eq(locale == :de ? "Bei Stretta kaufen — 0,99 €" : "Buy on Stretta — €0.99")
            expect(area.css(".dl-hint--warn")).to be_empty
            expect(area.at_css(".dl-bulk tbody th").text).to eq(locale == :de ? "ab 1 Stück" : "from 1 copy")
            expect(area.at_css(".dl-bulk td").text).to eq(price)
          end
        end

        it "withholds a conflicting first price with minimum #{minimum.inspect} instead of quoting the base price" do
          prices = [0.99, 1.05].map { |price| { "amount" => 1, "price" => price } }
          score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => minimum, "bulk_prices" => prices }.compact)
          page = score_page(score, locale)
          expect(page.css(".score-fact-price, .dl-tiers, .dl-hint--warn")).to be_empty
          expect(product_for(page)).not_to have_key("offers")
          each_placement(page) do |area|
            expect(area.at_css(".dl-btn--buy").text.strip).to eq(locale == :de ? "Bei Stretta ansehen" : "View on Stretta")
          end
        end
      end

      it "limits the base price to the first copy before a conflict without inventing a minimum" do
        prices = [0.95, 1.05].map { |price| { "amount" => 2, "price" => price } }
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "bulk_prices" => prices })
        page = score_page(score, locale)
        expect(offer_for(page).fetch("eligibleQuantity")).to eq("@type" => "QuantitativeValue", "maxValue" => 1, "unitCode" => "EA")
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text.strip).to eq(buy_label)
          expect(area.css(".dl-hint--warn")).to be_empty
          expect(area.at_css(".dl-bulk tbody").text.squish).to eq(locale == :de ? "1 Stück 1,35 €" : "1 copy €1.35")
        end
      end

      it "keeps a single copy at its listed price" do
        score = create(:score, :stretta, price_eur: 1.35, stretta_metadata: { "minquantity" => 1 })
        page = score_page(score, locale)
        expect(offer_for(page)).not_to have_key("eligibleQuantity")
        expect(page.at_css(".score-fact-price").parent.at_css(".score-fact-label").text).to eq(locale == :de ? "Preis" : "Price")
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text.strip).to eq(buy_label)
          expect(area.at_css(".dl-btn--buy")["aria-describedby"]).to be_nil
          expect(area.css(".dl-hint--warn, .dl-bulk")).to be_empty
        end
      end

      [nil, 0, -1].each do |price|
        it "omits an incomplete minimum and uses the view link for a #{price.inspect} price" do
          prices = [{ "amount" => 1, "price" => 0.99 }]
          score = create(:score, :stretta, price_eur: price, stretta_metadata: metadata.merge("bulk_prices" => prices))
          page = score_page(score, locale)
          expect(product_for(page)).not_to have_key("offers")
          expect(product_for(page)).not_to have_key("isAccessibleForFree")
          expect(page.css(".score-fact-price")).to be_empty
          each_placement(page) do |area|
            expect(area.at_css(".dl-btn--buy").text.strip).to eq(locale == :de ? "Bei Stretta ansehen" : "View on Stretta")
            expect(area.css(".dl-hint--warn, .dl-tiers")).to be_empty
          end
        end
      end

      it "keeps a valid Stretta action and price at unknown availability without claiming stock or delivery formats" do
        score = create(:score, :stretta, available_for_sale: nil, price_eur: 1.35, stretta_metadata: { "product_type" => "physical" })
        page = score_page(score, locale)
        expect(offer_for(page)).to include("price" => "1.35")
        expect(offer_for(page)).not_to have_key("availability")
        expect(product_for(page)).not_to have_key("image")
        description = page.at_css('meta[name="description"]')["content"]
        expect(description).to eq(product_for(page)["description"])
        expect(description).not_to match(/digital|print|gedruckt|available|verfügbar|bestellbar/i)
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text.strip).to eq(buy_label)
        end
      end

      it "keeps SMD pricing in dollars without Stretta order information" do
        score = create(:score, :smd, price_usd: 3.75, stretta_metadata: metadata)
        page = score_page(score, locale)
        expect(offer_for(page)).to include("price" => "3.75", "priceCurrency" => "USD")
        expect(offer_for(page)).not_to have_key("availability")
        expect(page.at_css('meta[name="description"]')["content"]).not_to match(/digital|available|verfügbar|download|PDF/i)
        each_placement(page) do |area|
          expect(area.at_css(".dl-btn--buy").text.strip).to eq(locale == :de ? "Bei SMD kaufen — $3.75" : "Buy on SMD — $3.75")
          expect(area.css(".dl-hint--warn, .dl-bulk")).to be_empty
        end
      end

      it "keeps free download links without buying or order information" do
        score = create(:score, :pdmx, price_eur: 1.35, available_for_sale: true)
        page = score_page(score, locale)
        data = page.css('script[type="application/ld+json"]').map { |script| JSON.parse(script.text) }
        composition = data.find { |entry| entry["@type"] == "MusicComposition" }
        expect(composition).to include("isAccessibleForFree" => true, "encoding" => include("encodingFormat" => "application/pdf"))
        expect(composition).not_to have_key("offers")
        expect(page.at_css('meta[name="description"]')["content"]).to include(locale == :de ? "Kostenlose PDF-Noten." : "Free PDF sheet music.")
        each_placement(page) do |area|
          expect(area.css(".dl-btn").map { |link| link["href"] }).to match_array(
            %w[pdf mid mxl].map { |format| file_score_path(score, format, download: true, locale: (:de if locale == :de)) }
          )
          expect(area.css(".dl-btn--buy, .dl-hint--warn, .dl-bulk")).to be_empty
        end
      end
    end
  end
end
