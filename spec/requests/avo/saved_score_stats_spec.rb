require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "Avo saved score stats", type: :request do
  include ActiveRecord::Assertions::QueryAssertions

  before do
    travel_to(Time.utc(2027, 1, 2))
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :user).and_return("admin")
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :password).and_return("secret")
  end

  def admin_headers(password = "secret")
    { "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", password) }
  end

  def stats
    get "/admin/saved_score_stats", params: { days: 180 }, headers: admin_headers
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  def rows(page)
    page.css("tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
  end

  it "links to Saved Scores once in the rendered sidebar on all three dashboards" do
    %w[/admin/analytics /admin/affiliate_stats /admin/saved_score_stats].each do |path|
      get path, headers: admin_headers
      expect(response).to have_http_status(:ok)
      sidebars = Nokogiri::HTML(response.body).css(".avo-sidebar")
      expect(sidebars).not_to be_empty
      sidebars.each do |sidebar|
        link = sidebar.css('a[href="/admin/saved_score_stats"]').sole
        expect(link.text.squish).to eq("Saved Scores")
      end
    end
  end

  it "denies anonymous, unauthenticated frame and incorrect-password requests" do
    [{}, { "Turbo-Frame" => "stats" }, admin_headers("wrong")].each do |headers|
      get "/admin/saved_score_stats", headers: headers
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).not_to include("Visits with a save")
    end
  end

  it "shows a fixed window without claiming missing days as zero" do
    page = stats
    expect(page.text.squish).to include("2026-12-05 – 2027-01-01 UTC", "Coverage may be partial", "No editions to show")
    expect(rows(page)).to be_empty
  end

  it "groups only marked non-internal visits including direct traffic, without hosts, small cells or rates" do
    [[5, 28, nil, "mobile", "DE"], [4, 1, "external.test", "tablet", "GB"], [5, 1, "external.test", nil, "XX"],
     [5, 1, "scorebase.org", "desktop", "US"], [5, 0, nil, "mobile", "DE"], [5, 29, nil, "mobile", "DE"]].each do |count, age, host, device, country|
      date = Date.current - age
      count.times do
        visit = Ahoy::Visit.create!(started_at: date.noon, device_type: device, country: country, referring_domain: host)
        2.times { SavedScoreVisit.mark(date, visit.id) }
      end
    end
    Ahoy::Visit.create!(started_at: Date.yesterday.noon, device_type: "mobile", country: "DE")

    page = stats
    expect(rows(page)).to contain_exactly(["mobile", "5"], ["unknown", "5"], ["DE", "5"], ["Direct / unknown", "5"], ["External", "9"])
    expect(page.css("table").text).not_to match(/%|external\.test|scorebase\.org/)
  end

  it "counts repeats and deleted editions but ranks only current editions, independently of visits" do
    first = create(:score, :smd, main_instrument: "Piano", smd_category: "Piano Solo")
    second = create(:score, :stretta, title: first.title, instruments: "SATB")
    rare = create(:score, :cpdl)
    deleted = create(:score, :pdmx, deleted_at: Time.current)
    [[first, 28, 3], [first, 1, 2], [second, 1, 6], [rare, 1, 4], [deleted, 1, 20], [first, 0, 7], [first, 29, 8]].each do |score, age, total|
      SavedScoreAdd.create!(date: Date.current - age, score_id: score.id, total: total)
    end
    SavedListAction.create!(date: Date.yesterday, action: "open", total: 5)
    SavedListAction.create!(date: Date.yesterday, action: "follow", total: 4)
    SavedListAction.create!(date: Date.current, action: "remove", total: 6)

    page = nil
    assert_no_queries_match(/\bFROM\s+"?(?:ahoy_events|daily_stats)\b/i) do
      assert_queries_match(/\b(?:FROM|JOIN)\s+"?scores\b/i, count: 2) { page = stats }
    end
    expect(rows(page)).to contain_exactly(["Save", "35"], ["Open own list", "5"], ["smd", "5"], ["stretta", "6"],
      ["#{first.title} · ##{first.id}", first.composer, "smd", "Piano · Piano Solo", "7.19 USD", "5"],
      ["#{second.title} · ##{second.id}", second.composer, "stretta", "Choir", "12.80 EUR", "6"])
    expect(page.css("table a")).to be_empty
    expect(page.css("tbody").last.css("tr").first.text).to include("##{second.id}")
  end
end
