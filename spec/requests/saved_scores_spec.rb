require "rails_helper"

RSpec.describe "Saved scores", type: :request do
  let(:printed) { create(:stretta_edition, price_eur: 13.50, is_group_representative: true) }
  let(:digital) { create(:stretta_edition, product_type: "dl_marcreift", price_eur: 7.25) }

  def resolve(*ids)
    post saved_editions_path(locale: :de), params: { saved_ids: ids }, as: :json
    Nokogiri::HTML.fragment(response.body)
  end

  it "links to the localized collection from the header and compact results bar" do
    get root_path(locale: :de), params: { q: "Suite" }
    page = Nokogiri::HTML(response.body)
    ["body > header", ".results-bar"].each do |container|
      link = page.css("#{container} a[href='/de/saved']").sole
      expect(link.at_css(".sr-only").text).to eq("Merkliste")
      expect(link["aria-label"]).to be_nil
      expect(link.at_css('[data-bookmarks-target="count"]')).to be_present
    end
  end

  it "offers a separate bookmark for the concrete result, not a button inside a link" do
    printed
    digital
    get root_path(locale: :de), params: { q: "Suite" }
    card = Nokogiri::HTML(response.body).css(".bookmark-card").sole
    expect(card.at_css("button")["data-id"]).to eq(printed.id.to_s)
    expect(card.css("a button")).to be_empty
    expect(card.at_css(".saved-format").text).to eq("Druckausgabe")
    expect(card.at_css("small")["data-id"]).to eq(digital.id.to_s)
  end

  it "keeps the selection off the page URL and out of indexing" do
    get saved_scores_path
    page = Nokogiri::HTML(response.body)
    expect(page.at_css('meta[name="robots"]')["content"]).to include("noindex")
    expect(page.at_css("body[data-public-page]")).to be_nil
    expect(page.at_css("section[data-saved-url-value]")["data-saved-url-value"]).to eq("/saved/editions")
  end

  it "distinguishes browser storage, the separate save counts and the existing cookie promise in both languages" do
    get "/de/impressum"
    expect(response.body).to include("verzichtet auf Analyse- und Werbe-Cookies", "in diesem Browser gespeichert",
                                     "Ausgabennummer", "getrennt vom Besuch", "Gerätetyp", "direkt/unbekannt oder extern",
                                     "Land (falls bekannt)", "28 UTC-Tage")
    get "/impressum"
    expect(response.body).to include("no analytics or advertising cookies", "stored in this browser",
                                     "edition IDs", "separately from the visit", "device type", "direct or unknown versus external",
                                     "country where available", "28 UTC days")
  end

  it "shows verified formats together in selection order without creating views" do
    free = create(:score, :with_pdf, :with_thumbnail_url, title: printed.title)
    ids = [ digital.id, free.id, printed.id ]
    page = resolve(*ids, free.id)
    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(request.filtered_parameters["saved_ids"]).to eq("[FILTERED]")
    pair = [ digital.id, printed.id ].min.to_s
    expect(page.css("article").map { |item| item["data-pair"] }).to eq([ pair, "", pair ])
    expect(page.css(".saved-edition a").first.text.squish).to include("Digitale Ausgabe 7,25 €")
    expect(page.css(".saved-edition a").last.text.squish).to include("Druckausgabe 13,50 €")
    expect(page.css(".saved-edition a").map { |link| link["href"] }).to eq([ digital, free, printed ].map { |s| score_path(s, locale: :de) })
    expect(page.css(".saved-edition a").map { |link| link["data-action"] }).to all(eq("click->saved#follow"))
    link = page.at_css("a[href='#{score_path(free, locale: :de)}']")
    expect(link.at_css("img")["alt"]).to eq("")
    expect(link.at_css("h3").text).to eq(free.title)
    expect(link.at_css("p").text).to include(free.composer)
    expect(page.css("a button")).to be_empty
    expect(Score.where(id: ids).sum(:views)).to eq(0)
  end

  it "keeps ambiguous editions separate, even when titles and order numbers match" do
    create(:stretta_edition)
    expect(resolve(printed.id, digital.id).css("article").map { |item| item["data-pair"] }).to eq([ "", "" ])
  end

  it "identifies format partners even when requested in separate batches" do
    ids = [ printed.id, digital.id ]
    keys = ids.map { |id| resolve(id).at_css("article")["data-pair"] }
    expect(keys).to eq([ ids.min.to_s ] * 2)
  end

  it "does not render removal controls for an incoming copy" do
    post saved_editions_path, params: { saved_ids: [ printed.id ], preview: true }, as: :json
    expect(response.body).to include(printed.title)
    expect(response.body).not_to match(/saved-remove|saved#follow/)
  end

  it "distinguishes choir editions, catalogue numbers and individual parts" do
    satb = create(:smd_choral_score)
    ssa = create(:smd_choral_score, smd_category: "SSA Choir")
    printed.update!(catalog_number: "Op. 21", stretta_metadata: printed.stretta_metadata.merge("itemtype" => "Trompete 1"))
    page = resolve(satb.id, ssa.id, printed.id)
    labels = page.css("button").map { |item| item["aria-label"] }
    expect(labels.first).to include("SATB")
    expect(labels.second).to include("SSA")
    expect(labels.last).to include("Trompete 1", "Op. 21")
    expect(page.text).to include("SATB", "SSA", "Trompete 1", "Op. 21")
  end

  it "shows the minimum with its total, and tolerates a score without source or files" do
    unknown = create(:score, source: nil)
    printed.update!(stretta_metadata: printed.stretta_metadata.merge("minquantity" => 3))
    page = resolve(unknown.id, printed.id)
    expect(page.at_css("strong").text).to eq("Ausgabe")
    expect(page.text.squish).to include("Mind. 3 Stück, 40,50 € gesamt")
  end

  it "leaves removed scores removable without disclosing their metadata" do
    printed.update!(deleted_at: Time.current)
    page = resolve(printed.id)
    expect(page.text).not_to include(printed.title)
    expect(page.css("a")).to be_empty
    expect(page.at_css("button")["data-id"]).to eq(printed.id.to_s)
  end

  it "refuses non-integer, unsafe and oversized requests" do
    [ [ "1" ], [ 0 ], [ 2**53 ], [ nil ], (1..101).to_a ].each do |ids|
      resolve(*ids)
      expect(response).to have_http_status(:bad_request)
    end
  end
end
