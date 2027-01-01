# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Language selector" do
  def document
    Nokogiri::HTML(response.body)
  end

  def expect_switch_to(path)
    links = document.css(".language-selector a")
    expect(links.map { |link| link["href"] }).to eq([path, path])
    expect(links.map { |link| link["data-turbo-prefetch"] }).to all(eq("false"))
  end

  describe "indexable pages" do
    let(:representative) { create(:score, :smd, group_key: "suite", is_group_representative: true) }
    let(:member) { create(:score, :smd, group_key: "suite", is_group_representative: false) }
    let(:free) { create(:score, title: "Vocal Prelude", instruments: "Voice, Piano") }
    let(:smd) { create(:score, :smd, title: free.title, main_instrument: "Choir") }
    let(:stretta) { create(:score, :stretta, title: free.title, instruments: "Voice, Piano") }

    before do
      ScoreSmdMatch.create!(score: free, smd_score: smd, rank: 1)
      ScoreStrettaMatch.create!(score: free, stretta_score: stretta, rank: 1)
      create_list(:score, 10, instruments: "Piano", period: "Baroque")
    end

    { "en" => "", "de" => "/de" }.each do |language, prefix|
      [nil, "de-DE,de;q=0.9", "en-US,en;q=0.9"].each do |preference|
        it "keeps #{language} copy, SEO and the partner tie-break with Accept-Language #{preference.inspect}" do
          paths = ["", "/scores/#{representative.id}", "/instruments", "/instruments/piano", "/periods/baroque/piano",
                   "/scores/#{member.id}", "/scores/#{free.id}"]
          paths.each do |path|
            url = "#{prefix}#{path}".presence || "/"
            get url, headers: { "Accept-Language" => preference }.compact
            html = document
            aggregate_failures(url) do
              expect(response).to have_http_status(:ok)
              expect(html.at_css("html")["lang"]).to eq(language)
              expect(html.at_css("header nav a.nav-icon-btn")["aria-label"]).to eq(I18n.t("nav.about", locale: language))
              expect_switch_to(language == "en" ? "/de#{path}" : (path.presence || "/"))
              canonical = html.at_css('link[rel="canonical"]')["href"]
              alternates = html.css("link[hreflang]").to_h { |link| [link["hreflang"], link["href"]] }
              if path == "/scores/#{member.id}"
                expect(canonical).to eq("http://www.example.com#{prefix}/scores/#{representative.id}")
                expect(alternates).to be_empty
              else
                expect(canonical).to eq("http://www.example.com#{url}")
                english = "http://www.example.com#{path.presence || '/'}"
                expect(alternates).to eq("en" => english, "de" => "http://www.example.com/de#{path}", "x-default" => english)
              end
              if path == "/scores/#{free.id}"
                winner = language == "de" ? stretta : smd
                expect(html.css(".pro-editions__hero-title").map { |link| link["href"] }).to eq(["#{prefix}/scores/#{winner.id}"])
              end
            end
          end
        end
      end
    end
  end

  [ ["/", "en", "English", "Deutsch"], ["/de", "de", "Deutsch", "English"] ].each do |path, language, current, other|
    it "offers the same two endonyms on desktop and mobile at #{path}, with no link on the current language" do
      get path, params: { locale: language == "en" ? "de" : "en" }
      html = document
      expect(html.at_css("html")["lang"]).to eq(language)
      expect(html.at_css("header summary").text.strip).to eq(language.upcase)
      expect(html.at_css("dialog summary").text.strip).to eq(current)
      expect(html.css(".language-selector").size).to eq(2)
      html.css(".language-selector").each do |selector|
        expect(selector["open"]).to be_nil
        expect(selector.at_css("summary")["aria-label"]).to include(current)
        expect(selector.css("li").map { |item| item.text.strip }).to eq(%w[English Deutsch])
        expect(selector.at_css('span[aria-current="true"]')["lang"]).to eq(language)
        expect(selector.css("a").map { |link| link.text.strip }).to eq([other])
      end
      expect_switch_to(language == "en" ? "/de" : "/")
    end
  end

  it "keeps the active score query, filters, sort and page, not routing options or private parameters" do
    create_list(:score, 25, title: "Prelude", instruments: "Piano", language: "German", time_signature: "4/4")
    search = { q: "Prelude", instrument: "piano", language: "German", source: "pdmx", time: "4/4", sort: "title", page: 2 }
    get "/de/scores", params: search.merge(host: "example.org", composer: "other", controller: "pages", email: "private", token: "secret")
    expect_switch_to("/scores?#{search.to_query}")
    expect(document.css('link[rel="canonical"], link[hreflang]')).to be_empty
  end

  it "keeps a flat language array on a score search, not arrays of other keys" do
    search = { language: %w[Latin German], q: "Prelude" }
    get "/scores", params: search.merge(sort: ["title"], token: ["private"])
    expect_switch_to("/de/scores?#{search.to_query}")
  end

  it "drops mixed scalar and array language keys, even when Rails would keep the last scalar" do
    get "/de/scores?language%5B%5D=German&language=Latin&q=Prelude"
    expect_switch_to("/scores?q=Prelude")
  end

  it "does not add the score language filter to a hub search" do
    get "/christmas/choir", params: { language: %w[German Latin], q: "Carol" }
    expect_switch_to("/de/christmas/choir?q=Carol")
  end

  it "preserves the hub slug and scoped search, excluding unrelated and nested parameters" do
    search = { q: "Fête & carol" }
    get "/christmas/choir", params: search.merge(ref: "private", key: "secret", sort: { token: "private" })
    expect_switch_to("/de/christmas/choir?#{search.to_query}")
  end

  it "does not carry even known search keys onto non-listing routes" do
    ["/scores/#{create(:score).id}", "/about", "/impressum", "/pro", "/composers"].each do |path|
      get path, params: { q: "private", page: 2, sort: "title", host: "example.org" }
      expect_switch_to("/de#{path}")
    end
  end
end
