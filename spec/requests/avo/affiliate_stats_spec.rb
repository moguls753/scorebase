require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "Avo affiliate stats", type: :request do
  include ActiveRecord::Assertions::QueryAssertions

  let(:admin_user) { "admin" }
  let(:admin_password) { "test-secret" }

  # CI runs without RAILS_MASTER_KEY, so real credentials are unreadable and Avo's
  # authenticate_with would raise. Stub the two lookups it makes.
  before do
    travel_to(Time.utc(2026, 12, 27, 12))
    credentials = Rails.application.credentials
    allow(credentials).to receive(:dig).and_call_original
    allow(credentials).to receive(:dig).with(:basic_auth, :user).and_return(admin_user)
    allow(credentials).to receive(:dig).with(:basic_auth, :password).and_return(admin_password)
  end

  def admin_get(path)
    get path, headers: {
      "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials(
        admin_user, admin_password
      )
    }
  end

  def get_affiliate_stats
    admin_get "/admin/affiliate_stats"
  end

  def rows
    Nokogiri::HTML(response.body).css("tbody tr").map { |row| row.css("th, td").map { |cell| cell.text.squish } }
  end

  it "shows page and click visits independently per qualified base on both dashboards" do
    create(:daily_stat, date: Date.current, visits: 1100, human_visits: 1000, smd_page_visits: 200,
                        human_converting_visits: 6, smd_clicks_by_score: { "1" => 40 })
    create(:daily_stat, date: Date.current - 20, human_visits: 50,
                        partner_page_visits: { "stretta" => 0 }, partner_converting_visits: { "stretta" => 1 },
                        partner_clicks_by_score: { "stretta" => { "2" => 2 } })
    create(:daily_stat, date: Date.current - 30, visits: 900, human_visits: 800, smd_page_visits: 50,
                        human_converting_visits: 30, smd_clicks_by_score: { "1" => 30 })

    %w[/admin/affiliate_stats /admin/analytics].each do |path|
      admin_get path
      expect(response).to have_http_status(:ok)
      expect(rows).to include(["Sheet Music Direct", "1/30", "1,000", "200 (20.0%)", "6 (0.6%)", "40"],
                              ["Stretta Music", "1/30", "50", "0 (0.0%)", "1 (2.0%)", "2"])
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("1,050 qualified visits", "2/30 days measured", "#{Date.current - 29} – #{Date.current} UTC")
      expect(text).not_to match(/Buy Click Rate|Reached a Paid Score|real people|real browser|bot surge/i)
    end
  end

  it "excludes backfilled zeroes and partial-day events from summaries, daily rows and rankings" do
    travel_to(Time.utc(2026, 8, 19, 12))
    target = create(:score, :stretta, title: "Partial day target")
    [15, 16, 17].each do |day|
      partial = day == 16
      create(:daily_stat, date: Date.new(2026, 8, day), visits: 2, human_visits: 1,
                          partner_page_visits: { "stretta" => partial ? 1 : 0 },
                          partner_converting_visits: { "stretta" => partial ? 1 : 0 },
                          partner_clicks_by_score: { "stretta" => partial ? { target.id.to_s => 2 } : {} })
    end

    get_affiliate_stats
    expect(rows).to include(["Stretta Music", "1/30", "1", "0 (0.0%)", "0 (0.0%)", "0"],
                            ["2026-08-15", "1", "—", "—"], ["2026-08-16", "1", "—", "—"], ["2026-08-17", "1", "—", "0"])
    expect(response.body).not_to include(target.title)

    admin_get "/admin/analytics?days=180"
    expect(rows).to include(["Stretta Music", "1/180", "1", "0 (0.0%)", "0 (0.0%)", "0"])
  end

  it "distinguishes small positive shares from measured zero and explains legacy click signals" do
    create(:daily_stat, visits: 2500, human_visits: 2500, smd_page_visits: 1,
                        human_converting_visits: 1, smd_clicks_by_score: { "1" => 1 })

    %w[/admin/affiliate_stats /admin/analytics].each do |path|
      admin_get path
      expect(rows).to include(["Sheet Music Direct", "1/30", "2,500", "1 (<0.1%)", "1 (<0.1%)", "1"])
      expect(Nokogiri::HTML(response.body).text.squish).to include("redirect requests")
    end
  end

  it "distinguishes unavailable data, measured zero events and an undefined share in summaries and daily rows" do
    create(:daily_stat, date: Date.current, human_visits: nil)
    create(:daily_stat, date: Date.yesterday, human_visits: 0, smd_page_visits: 0,
                        human_converting_visits: 0, smd_clicks_by_score: {})
    create(:daily_stat, date: Date.current - 2, human_visits: 5,
                        partner_page_visits: { "stretta" => 1 }, partner_clicks_by_score: { "stretta" => { "1" => 4 } })

    get_affiliate_stats

    expect(rows).to include(["Sheet Music Direct", "1/30", "0", "0 (—)", "0 (—)", "0"],
                            ["Stretta Music", "0/30", "—", "—", "—", "—"],
                            ["#{Date.current} · partial", "—", "—", "—"],
                            [Date.yesterday.iso8601, "0", "0", "—"],
                            [(Date.current - 2).iso8601, "5", "—", "—"],
                            ["#{Date.current - 3} · missing", "—", "—", "—"])
    expect(response.body).to include("Sheet Music Direct Clicks", "Stretta Music Clicks")
  end

  it "keeps missing coverage distinct from zero when no days are measured" do
    create(:daily_stat, human_visits: nil)
    get_affiliate_stats
    expect(Nokogiri::HTML(response.body).text.squish).to include("— qualified visits", "0/30 days measured")
    expect(rows).to include(["Sheet Music Direct", "0/30", "—", "—", "—", "—"])
  end

  it "ranks valid active targets by event partner without moving ambiguous clicks or losing lower ranks" do
    score = create(:score, :stretta, title: "Matched target")
    deleted = create(:score, :smd, deleted_at: Time.current, title: "Deleted target")
    unmeasured = create(:score, :smd, title: "Partial day")
    missing = (1..20).to_h { |offset| [(score.id + 1000 + offset).to_s, 10] }
    smd_clicks = missing.merge(score.id.to_s => 2, deleted.id.to_s => 5, "#{score.id}x" => 6, (2**63).to_s => 7)
    create(:daily_stat, human_visits: 10, partner_page_visits: { "smd" => 1, "stretta" => 1 },
                        partner_converting_visits: { "smd" => 1, "stretta" => 1 },
                        partner_clicks_by_score: { "smd" => smd_clicks, "stretta" => { score.id.to_s => 1, "#{score.id}x" => 3 } })
    create(:daily_stat, date: Date.yesterday, human_visits: 10, smd_clicks_by_score: { unmeasured.id.to_s => 10 })

    get_affiliate_stats

    expect(rows).to include(["Sheet Music Direct", "1/30", "10", "1 (10.0%)", "1 (10.0%)", "220"],
                            ["Stretta Music", "1/30", "10", "1 (10.0%)", "1 (10.0%)", "4"],
                            ["Matched target", score.composer, "Stretta Music", "1"])
    expect(response.body).not_to match(/Deleted target|Partial day/)
  end

  it "shows referred entry conversion separately from raw clicks by button" do
    time = Date.yesterday.noon
    score = create(:score, :smd, smd_category: "SATB Choir")
    visit = Ahoy::Visit.create!(started_at: time, referring_domain: "google.com")
    Ahoy::Event.create!(visit: visit, time: time, name: "$view", properties: { page: "/de/scores/#{score.id}" })
    2.times do
      Ahoy::Event.create!(visit: visit, time: time, name: "SMD click",
                          properties: { score_id: score.id, placement: "sidebar" })
    end

    assert_queries_match(/\bFROM\s+"?ahoy_events\b/i, count: 1) do
      assert_queries_match(/\bFROM\s+"?daily_stats\b/i, count: 1) do
        get_affiliate_stats
      end
    end

    expect(response.body).to include("#{Date.current - 28} – #{Date.yesterday} UTC")
    expect(rows).to include([ "Sheet Music Direct · Choir", "1", "1", "0", "1", "100.00%" ])
    expect(rows).to include([ "Sidebar button", "2", "0" ])
  end
end
