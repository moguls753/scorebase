# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Stretta formats", type: :request do
  let!(:printed) { create(:stretta_edition, price_eur: 13.50) }
  let!(:download) { create(:stretta_edition, product_type: "dl_marcreift", price_eur: 7.25, original_price_eur: 9) }

  def check_actions(score, alternative, locale:, heading:, choices:, buy:, direction:)
    path = score_path(id: score.id, locale: locale)
    get path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('link[rel="canonical"]')["href"]).to end_with(path)
    expect(page.css('.dl-row [data-controller="stretta-format"]')).to be_empty

    { ".score-mobile-downloads" => "mobile", ".score-downloads-card" => "sidebar" }.each do |selector, placement|
      actions = page.at_css(selector)
      expect(actions.css("a").size).to eq(2)
      button = actions.css('[data-controller="buy-redirect"]').sole
      group = actions.css('[role="group"]').sole
      expect(group.next_element).to eq(button)
      expect(page.css("##{group['aria-labelledby']}").sole.text.strip).to eq(heading)
      options = group.css('[aria-current], a')
      expect(options.map { |option| option.text.squish }).to eq(choices)
      current = group.css('[aria-current="page"]').sole
      expect(current).to eq(score == printed ? options.first : options.last)
      expect(current.name).not_to eq("a")
      expect(current["tabindex"]).to be_nil
      expect(page.css("##{button['aria-describedby']}").sole).to eq(current.at_css("[id]"))

      expect(button.text.strip).to eq(buy)
      expect(button["aria-label"]).to eq(buy)
      expect(button["data-buy-redirect-url-value"]).to eq(stretta_redirect_path(id: score.external_id))
      expect(button["data-buy-redirect-event-value"]).to eq("Stretta click")
      expect(button["data-buy-redirect-placement-value"]).to eq(placement)
      expect(button["data-buy-redirect-score-id-value"]).to eq(score.id.to_s)
      expect(button["data-buy-redirect-page-score-id-value"]).to eq(score.id.to_s)

      switch = group.css('a[data-controller="stretta-format"]').sole
      expect(switch["href"]).to eq(score_path(id: alternative.id, locale: locale))
      expect(switch["target"]).to be_nil
      expect(switch["tabindex"]).to be_nil
      expect(switch["data-action"]).to eq("click->stretta-format#track")
      expect(switch["data-stretta-format-direction-value"]).to eq(direction)
      expect(switch["data-turbo-prefetch"]).to eq("false")
      expect(switch.to_html).not_to include("buy-redirect", "/go/", "Stretta click", "dl-btn")
    end
  end

  it "keeps print on the left and links only the other edition above the English buy button" do
    choices = ["Print edition €13.50", "Digital edition €7.25"]
    check_actions(printed, download, locale: nil, heading: "Edition", choices: choices,
                  buy: "Buy on Stretta — €13.50", direction: "print_to_download")
    check_actions(download, printed, locale: nil, heading: "Edition", choices: choices,
                  buy: "Buy on Stretta — €7.25", direction: "download_to_print")
  end

  it "keeps the labels, both prices and both directions in the German locale" do
    choices = ["Druckausgabe 13,50 €", "Digitale Ausgabe 7,25 €"]
    check_actions(printed, download, locale: :de, heading: "Ausgabe", choices: choices,
                  buy: "Bei Stretta kaufen — 13,50 €", direction: "print_to_download")
    check_actions(download, printed, locale: :de, heading: "Ausgabe", choices: choices,
                  buy: "Bei Stretta kaufen — 7,25 €", direction: "download_to_print")
  end

  it "quotes the first tier both ways with or without an explicit one-copy minimum" do
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("bulk_prices" => [{ "amount" => 1, "price" => 10 }]))
    download.update!(stretta_metadata: download.stretta_metadata.merge("minquantity" => "1", "bulk_prices" => [{ "amount" => 1, "price" => 6 }]))
    choices = ["Print edition €10.00", "Digital edition €6.00"]
    check_actions(printed, download, locale: nil, heading: "Edition", choices: choices,
                  buy: "Buy on Stretta — €10.00", direction: "print_to_download")
    check_actions(download, printed, locale: nil, heading: "Edition", choices: choices,
                  buy: "Buy on Stretta — €6.00", direction: "download_to_print")
  end

  it "never sells the other format under the current edition's name when the slug names that other product" do
    printed.update!(partner_slug: "print-nr-#{download.external_id}")
    get score_path(id: printed.id)
    page = Nokogiri::HTML(response.body)
    expect(page.css('.stretta-format, .dl-btn--buy, .score-fact-price')).to be_empty
    data = page.css('script[type="application/ld+json"]').map { |script| JSON.parse(script.text) }
    expect(data.find { |entry| entry["@type"] == "Product" }).not_to have_key("offers")

    get score_path(id: download.id)
    page = Nokogiri::HTML(response.body)
    expect(page.css('.stretta-format')).to be_empty
    expect(page.css('.dl-btn--buy').map { |button| button.text.strip }).to eq(["Buy on Stretta — €7.25"] * 2)
  end

  it "withholds both switches when the first copy has conflicting prices" do
    prices = [10, 11].map { |price| { "amount" => 1, "price" => price } }
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("bulk_prices" => prices))
    [printed, download].each do |edition|
      get score_path(id: edition.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('data-controller="stretta-format"', "€13.50")
    end
  end

  it "keeps the current edition's minimum, volume prices and VAT hint below the buy button" do
    printed.update!(stretta_metadata: printed.stretta_metadata.merge(
      "minquantity" => 3, "bulk_prices" => [{ "amount" => 10, "price" => 12 }]
    ))
    get score_path(id: printed.id)
    page = Nokogiri::HTML(response.body)
    sidebar = page.at_css(".score-downloads-card")
    expect(sidebar.css(".dl-btn--buy").sole.text.strip).to eq("Buy on Stretta — €40.50 total")
    expect(sidebar.at_css(".dl-hint--warn").text.strip).to eq("Min. 3 copies at €13.50 each")
    expect(sidebar.at_css(".dl-bulk").text.squish).to include("from 10 copies €12.00")
    expect(sidebar.text).to include("incl. VAT")
    [sidebar, page.at_css(".score-mobile-downloads")].each do |actions|
      button = actions.at_css(".dl-btn--buy")
      expect(button.previous_element.at_css('[aria-current="page"]').text.squish).to eq("Print edition Min. 3 copies, €40.50 total")
      expect(button.next_element).to eq(actions.at_css(".dl-hint--warn"))
      descriptions = button["aria-describedby"].split.map { |id| page.css("##{id}").sole.text.strip }
      expect(descriptions).to eq(["Print edition", "Min. 3 copies at €13.50 each"])
    end
  end

  it "quotes the same minimum and tier total as the destination buy box in both layouts and locales" do
    tiers = [{ "amount" => 2, "price" => 11.5 }, { "amount" => 2, "price" => 11 }, { "amount" => 3, "price" => 10 }]
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => "4", "bulk_prices" => tiers))
    { nil => ["Print edition Min. 4 copies, €40.00 total", "Buy on Stretta — €40.00 total"],
      de: ["Druckausgabe Mind. 4 Stück, 40,00 € gesamt", "Bei Stretta kaufen — 40,00 € gesamt"] }.each do |locale, (label, buy)|
      get score_path(id: download.id, locale: locale)
      links = Nokogiri::HTML(response.body).css('a[data-controller="stretta-format"]')
      expect(links.map { |link| link.text.squish }).to eq([label, label])
      get links.first["href"]
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.css('.dl-stack [aria-current="page"]').map { |item| item.text.squish }).to eq([label, label])
      expect(page.css(".dl-btn--buy").map { |button| button.text.strip }).to eq([buy, buy])
    end
  end

  it "keeps two different minimum totals separate from the current per-copy offer and struck price" do
    printed.update!(price_eur: 82.46, stretta_metadata: printed.stretta_metadata.merge("minquantity" => 20))
    download.update!(stretta_metadata: download.stretta_metadata.merge(
      "minquantity" => 10, "bulk_prices" => [{ "amount" => 5, "price" => "6.235" }]
    ))
    get score_path(id: download.id, locale: :de)
    page = Nokogiri::HTML(response.body)
    groups = page.css('.dl-stack [role="group"]')
    expect(groups.size).to eq(2)
    groups.each do |group|
      expect(group.at_css("a").text.squish).to eq("Druckausgabe Mind. 20 Stück, 1.649,20 € gesamt")
      expect(group.at_css('[aria-current="page"]').text.squish).to eq("Digitale Ausgabe Mind. 10 Stück, 62,40 € gesamt")
    end
    expect(page.at_css(".dl-btn--buy").text.strip).to eq("Bei Stretta kaufen — 62,40 € gesamt")
    expect(page.at_css(".score-fact-price").text.squish).to eq("6,24 € 9,00 €")
    expect(page.at_css(".score-fact-price s").text).to eq("9,00 €")
    data = page.css('script[type="application/ld+json"]').map { |script| JSON.parse(script.text) }
    offer = data.find { |entry| entry["@type"] == "Product" }.fetch("offers")
    expect(offer).to include("price" => "6.24", "priceCurrency" => "EUR", "eligibleQuantity" => include("minValue" => 10))
  end

  it "keeps the minimum notice and withholds both switches when the effective tier conflicts" do
    tiers = [11, 12].map { |price| { "amount" => 3, "price" => price } }
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => 3, "bulk_prices" => tiers))
    get score_path(id: printed.id)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css(".dl-btn--buy").text.strip).to eq("View on Stretta")
    expect(page.at_css(".dl-hint--warn").text.strip).to eq("Min. 3 copies")
    expect(page.css('.dl-tiers, .stretta-format, [data-controller="stretta-format"]')).to be_empty
    get score_path(id: download.id)
    expect(response.body).not_to include('data-controller="stretta-format"', "€13.50")
  end

  it "does not mistake an array for a minimum or advertise a price for that alternative" do
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => [3]))
    get score_path(id: printed.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Buy on Stretta — €13.50")
    expect(response.body).not_to include('data-controller="stretta-format"', "Min. 3 copies")
    get score_path(id: download.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('data-controller="stretta-format"', "€13.50")
  end

  it "links to the exact part and back without substituting its group representative" do
    representative = create(:stretta_edition, is_group_representative: true,
                            stretta_metadata: printed.stretta_metadata.merge("itemtype" => "Einzelstimme"))
    get score_path(id: download.id)
    link = Nokogiri::HTML(response.body).at_css('a[data-controller="stretta-format"]')
    expect(link["href"]).to eq(score_path(printed))
    get link["href"]
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('link[rel="canonical"]')["href"]).to end_with(score_path(representative))
    expect(page.at_css(".dl-btn--buy")["data-buy-redirect-score-id-value"]).to eq(printed.id.to_s)
    expect(page.at_css('a[data-controller="stretta-format"]')["href"]).to eq(score_path(download))
  end

  it "looks up the partner only once across both placements, and not for other sources" do
    expect(Stretta::FormatPartner).to receive(:for).with(printed).once.and_call_original
    get score_path(id: printed.id)
    [create(:score, :smd), create(:score, :pdmx)].each do |score|
      get score_path(id: score.id)
      expect(response.body).not_to include('data-controller="stretta-format"')
    end
  end

  it "shows neither a selector nor a format label without a usable alternative" do
    download.update!(price_eur: nil)
    get score_path(id: printed.id, locale: :de)
    page = Nokogiri::HTML(response.body)
    expect(page.css('.stretta-format, [data-controller="stretta-format"], .dl-btn--buy[aria-describedby]')).to be_empty
    expect(page.at_css(".score-mobile-downloads").text.squish).to eq("Bei Stretta kaufen — 13,50 €")
    expect(page.at_css(".score-downloads-card").text.squish).to eq(
      "Bei Stretta kaufen — 13,50 € Verlagsausgabe von Stretta Music · inkl. MwSt."
    )
  end

  it "leaves an unknown format unlabelled and keeps the original CTA" do
    printed.update!(stretta_metadata: nil)
    get score_path(id: printed.id)
    expect(response.body).to include("Buy on Stretta — €13.50")
    expect(response.body).not_to include("Print edition", "Digital edition", 'data-controller="stretta-format"')
  end

  it "does not count a Turbo prefetch or a page request as a switch or a purchase" do
    expect do
      get score_path(id: download.id), headers: { "HTTP_X_SEC_PURPOSE" => "prefetch" }
      get score_path(id: printed.id)
    end.not_to change { Ahoy::Event.count }
  end
end
