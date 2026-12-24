# frozen_string_literal: true

require "rails_helper"

RSpec.describe "SMD choral voicings", type: :request do
  let!(:score) { create(:smd_choral_score) }

  [[nil, "Choral voicings", "SATB Choir", "2-Part Choir", "SSA Choir"],
   [:de, "Chorbesetzungen", "SATB-Chor", "Zweistimmiger Chor", "SSA-Chor"]].each do |locale, heading, satb, two_part, ssa|
    it "marks the current voicing and links internally under '#{heading}' without changing either buy action" do
      first = create(:smd_choral_score, smd_category: "2-Part Choir")
      second = create(:smd_choral_score, smd_category: "SSA Choir")
      path = score_path(id: score.id, locale: locale)
      get path
      expect(response).to have_http_status(:ok)

      page = Nokogiri::HTML(response.body)
      expect(page.at_css('link[rel="canonical"]')["href"]).to end_with(path)
      nav = page.css('.score-sidebar-inner > nav[aria-labelledby="smd-choral-voicings"]').sole
      expect(nav.css("#smd-choral-voicings").sole.text).to eq(heading)
      current = nav.css('[aria-current="page"]').sole
      expect(current.text).to include(satb)
      expect(current.name).not_to eq("a")
      links = nav.css("a")
      expect(links.map(&:text)).to eq([two_part, ssa])
      expect(links.map { |link| link["href"] }).to eq([first, second].map { |other| score_path(id: other.id, locale: locale) })
      expect(nav.css("[data-controller], [data-action], .dl-btn, .mm-card")).to be_empty

      buttons = page.css('[data-controller="buy-redirect"]')
      expect(buttons.map { |button| button["data-buy-redirect-placement-value"] }).to match_array(%w[mobile sidebar])
      expect(buttons.map { |button| button["data-buy-redirect-url-value"] }).to all(eq(smd_redirect_path(smd_id: score.external_id)))
      expect(buttons.map { |button| button["data-buy-redirect-score-id-value"] }).to all(eq(score.id.to_s))
      expect(buttons.map { |button| button["data-buy-redirect-page-score-id-value"] }).to all(eq(score.id.to_s))
      expect(buttons.map { |button| button["data-buy-redirect-event-value"] }).to all(eq("SMD click"))

      expect { get links.first["href"] }.not_to change { Ahoy::Event.where(name: "SMD click").count }
      target = Nokogiri::HTML(response.body)
      expect(target.at_css('link[rel="canonical"]')["href"]).to end_with(links.first["href"])
      expect(target.css('nav [aria-current="page"]').sole.text).to include(two_part)
      expect(target.css('nav[aria-labelledby="smd-choral-voicings"] a').map { |link| link["href"] }).to include(path)
    end
  end

  it "renders no navigation when only a package or a generic category is available" do
    create(:smd_choral_score, smd_category: "Choir Instrumental Pak")
    create(:smd_choral_score, smd_category: "Choir")
    get score_path(id: score.id)
    expect(response.body).not_to include("smd-choral-voicings")
  end

  it "leaves part navigation and the representative canonical alone" do
    score.update!(group_key: "parts")
    representative = create(:smd_choral_score, group_key: "parts", is_group_representative: true)
    create(:smd_choral_score, smd_category: "SSA Choir")
    get score_path(id: score.id)

    page = Nokogiri::HTML(response.body)
    target = score_path(id: representative.id)
    expect(page.at_css('link[rel="canonical"]')["href"]).to end_with(target)
    expect(page.css(".grouped-parts a").sole["href"]).to eq(target)
    expect(response.body).not_to include("smd-choral-voicings")
  end
end
