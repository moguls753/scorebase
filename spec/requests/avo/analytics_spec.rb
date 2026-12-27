require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "Avo analytics", type: :request do
  include ActiveRecord::Assertions::QueryAssertions

  before do
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :user).and_return("admin")
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :password).and_return("secret")
  end

  def analytics(days)
    get "/admin/analytics", params: { days: days }, headers: {
      "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret")
    }
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  it "keeps a full ISO calendar across New Year, including a gap, a measured zero and a partial day" do
    travel_to(Time.utc(2027, 1, 2, 12)) do
      create(:daily_stat, date: Date.new(2026, 12, 29), visits: 6, human_visits: nil)
      create(:daily_stat, date: Date.new(2026, 12, 30), visits: 5, human_visits: 0)
      create(:daily_stat, date: Date.new(2026, 12, 31), visits: 4, human_visits: 1)
      create(:daily_stat, date: Date.new(2027, 1, 2), visits: 3, human_visits: 2)

      page = analytics(5)

      chart = page.css("script").map(&:text).find { |script| script.include?("new Chartkick") }
      expect(chart).to include([["2026-12-29", 6], ["2026-12-30", 5], ["2026-12-31", 4], ["2027-01-01", nil], ["2027-01-02", 3]].to_json)
      expect(chart).to include([["2026-12-29", nil], ["2026-12-30", 0], ["2026-12-31", 1], ["2027-01-01", nil], ["2027-01-02", 2]].to_json)
      expect(chart).to include('"spanGaps":false')
      expect(page.text.squish).to include("2026-12-29 – 2027-01-02 UTC", "3/5 days measured", "2027-01-02 12:00 UTC",
                                         "2027-01-01 · missing", "2027-01-02 · partial")
    end
  end

  it "keeps the leap day separate from March 1" do
    travel_to(Time.utc(2028, 3, 1, 12)) do
      create(:daily_stat, date: Date.yesterday, human_visits: 2)
      create(:daily_stat, date: Date.current, human_visits: 3)
      expect(analytics(2).css("script").text).to include([["2028-02-29", 2], ["2028-03-01", 3]].to_json)
    end
  end

  it "distinguishes a small positive daily average and share from zero and no data" do
    travel_to(Time.utc(2026, 12, 27, 12)) do
      expect(analytics(30).text.squish).to include("— Qualified visits / measured day", "— Qualified share")
      29.times { |offset| create(:daily_stat, date: Date.yesterday - offset, visits: 1, human_visits: 0) }
      expect(analytics(30).text.squish).to include("0 Qualified visits / measured day", "0.0% Qualified share")
      create(:daily_stat, visits: 2471, human_visits: 1)
      expect(analytics(30).text.squish).to include("0.03 Qualified visits / measured day", "<0.1% Qualified share")
    end
  end

  it "keeps small breakdown shares distinct from the first displayable tenth of a percent" do
    create(:daily_stat, visits: 2000, human_visits: 2000, paths: { "/one" => 1, "/two" => 2, "/other" => 1997 },
                        devices: { "desktop" => 1000, "mobile" => 999, "unknown" => 1 })

    page = analytics(1)
    expect(page.css("tbody tr").map { |row| row.text.squish }).to include("/one 1 <0.1%", "/two 2 0.1%")
    expect(page.text.squish).to include("<0.1% unknown")
  end

  it "falls back to the default window for invalid parameters" do
    [["7"], "invalid"].each do |days|
      expect(analytics(days).text.squish).to include("#{Date.current - 29} – #{Date.current} UTC", "0/30 days measured")
    end
  end

  it "reads the window once, without raw event scans, and names the actual mix denominators" do
    create(:daily_stat, date: Date.current, visits: 4, human_visits: 3, countries: { "DE" => 2 },
                        devices: { "unknown" => 1, "desktop" => 1 }, paths: { "/" => 2, "/de" => 1, "/search" => 1 },
                        referrers: { "google.com" => 1, "mail.google.com" => 1, "notbing.org" => 1 })
    create(:daily_stat, date: Date.current - 179, human_visits: nil, referrers: { "bad.example" => 99 })

    assert_no_queries_match(/\b(?:FROM|JOIN)\s+"?ahoy_(?:events|visits)\b/i) do
      assert_queries_match(/\bFROM\s+"?daily_stats\b/i, count: 1) do
        page = analytics(181)
        text = page.text.squish
        expect(text).to include("1/180 days measured", "mail.google.com", "notbing.org", "google.com", "unknown",
                                "2 of 3 qualified visits with country data", "2 of 3 qualified visits with device data",
                                "4 visit–path pairs")
        expect(page.css("tbody tr").map { |row| row.text.squish }).to include("/ 2 50.0%")
        expect(text).not_to match(/bad\.example|Search Console clicks/)
        expect(page.css(".device-unknown svg")).to be_empty
      end
    end
  end
end
