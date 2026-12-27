require 'rails_helper'

RSpec.describe DailyStat, type: :model do
  describe '.aggregate_for!' do
    let(:date) { Date.new(2026, 8, 17) }
    let(:noon) { date.in_time_zone.change(hour: 12) }

    def make_visit(**overrides)
      Ahoy::Visit.create!({
        started_at: noon,
        visit_token: SecureRandom.uuid,
        visitor_token: SecureRandom.uuid
      }.merge(overrides))
    end

    context 'when there is no Ahoy data for the date' do
      it 'does not create a DailyStat row' do
        expect { described_class.aggregate_for!(date) }.not_to change { DailyStat.count }
      end

      it 'does not overwrite a pre-existing legacy row' do
        legacy = DailyStat.create!(date: date, visits: 5000, countries: { "DE" => 5000 })
        described_class.aggregate_for!(date)
        legacy.reload
        expect(legacy.visits).to eq(5000)
        expect(legacy.countries).to eq("DE" => 5000)
      end
    end

    context 'with pageviews, visits, and SMD clicks' do
      before do
        v1 = make_visit(country: "DE", browser: "Chrome", device_type: "desktop",
                        referring_domain: "google.com", user_agent: "UA-1")
        v2 = make_visit(country: "US", browser: "Firefox", device_type: "mobile",
                        referring_domain: nil, user_agent: "UA-2")
        Ahoy::Event.create!(visit: v1, name: "$view", properties: { "page" => "/scores/1" }, time: noon)
        Ahoy::Event.create!(visit: v1, name: "$view", properties: { "page" => "/scores/1" }, time: noon)
        Ahoy::Event.create!(visit: v2, name: "$view", properties: { "page" => "/search" },   time: noon)
        Ahoy::Event.create!(visit: v1, name: "SMD click", properties: { "score_id" => 42 }, time: noon)
        Ahoy::Event.create!(visit: v1, name: "SMD click", properties: { "score_id" => 42 }, time: noon)
        Ahoy::Event.create!(visit: v2, name: "SMD click", properties: { "score_id" => 99 }, time: noon)
      end

      it 'aggregates the human-visit basis into the dashboard JSON shape' do
        described_class.aggregate_for!(date)
        ds = DailyStat.find_by!(date: date)

        expect(ds.visits).to eq(2)
        expect(ds.human_visits).to eq(1)
        expect(ds.countries).to eq("DE" => 1)
        expect(ds.devices).to eq("desktop" => 1)
        expect(ds.referrers).to eq("google.com" => 1)
        expect(ds.paths).to eq("/scores/1" => 1)
        expect(ds.smd_clicks_by_score).to eq("42" => 2)
        expect(ds.human_converting_visits).to eq(1)
      end

      it 'is idempotent on repeat invocation' do
        described_class.aggregate_for!(date)
        snapshot = DailyStat.find_by(date: date).attributes.except("updated_at")
        described_class.aggregate_for!(date)
        expect(DailyStat.find_by(date: date).attributes.except("updated_at")).to eq(snapshot)
      end
    end

    context 'internal-referrer filtering' do
      it 'counts only external human visits across every breakdown' do
        external = make_visit(country: "DE", browser: "Chrome", device_type: "desktop",
                              referring_domain: "google.com", user_agent: "ext-ua")
        internal_a = make_visit(country: "US", browser: "Firefox", device_type: "mobile",
                                referring_domain: "scorebase.org", user_agent: "int-ua-a")
        internal_b = make_visit(country: "FR", browser: "Safari", device_type: "tablet",
                                referring_domain: "scorebase.org", user_agent: "int-ua-b")

        Ahoy::Event.create!(visit: external,   name: "$view", properties: { "page" => "/scores" },     time: noon)
        Ahoy::Event.create!(visit: internal_a, name: "$view", properties: { "page" => "/scores/123" }, time: noon)
        Ahoy::Event.create!(visit: internal_b, name: "$view", properties: { "page" => "/scores/456" }, time: noon)
        Ahoy::Event.create!(visit: internal_b, name: "SMD click", properties: { "score_id" => 7 },    time: noon)

        described_class.aggregate_for!(date)
        ds = DailyStat.find_by!(date: date)

        expect(ds.visits).to eq(1)
        expect(ds.human_visits).to eq(1)
        expect(ds.countries).to eq("DE" => 1)
        expect(ds.devices).to eq("desktop" => 1)
        expect(ds.referrers).to eq("google.com" => 1)
        expect(ds.paths).to eq("/scores" => 1)
        expect(ds.smd_clicks_by_score).to eq({})
        expect(ds.human_converting_visits).to eq(0)
      end
    end

    context 'before referrer capture began' do
      let(:earlier) { DailyStat::REFERRER_CAPTURE_STARTED_ON - 1 }
      let(:earlier_noon) { earlier.in_time_zone.change(hour: 12) }

      it 'leaves the human columns nil rather than writing a degraded value' do
        visit = make_visit(started_at: earlier_noon)
        2.times { Ahoy::Event.create!(visit: visit, name: "$view", properties: { "page" => "/" }, time: earlier_noon) }

        described_class.aggregate_for!(earlier)
        ds = DailyStat.find_by!(date: earlier)

        expect(ds.visits).to eq(1)
        expect(ds.human_visits).to be_nil
        expect(ds.human_converting_visits).to be_nil
      end
    end

    it "keeps the original SMD baseline without inventing measurements for later partners" do
      first = DailyStat::REFERRER_CAPTURE_STARTED_ON
      visit = make_visit(started_at: first.noon, referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", time: first.noon, properties: { page: "/" })
      Ahoy::Event.create!(visit: visit, name: "SMD click", time: first.noon, properties: { score_id: 7 })

      described_class.aggregate_for!(first)

      row = DailyStat.find_by!(date: first)
      expect(row.total_clicks("smd")).to eq(1)
      expect(row.partner_page_visits).to eq("smd" => 0)
      expect(row.partner_converting_visits).to eq("smd" => 1)
      expect(row.partner_clicks_by_score).to eq("smd" => { "7" => 1 })
    end

    it "leaves partial-day partner values intact but out of the daily funnel, not the raw event breakdown" do
      partial = Date.new(2026, 8, 16)
      visit = make_visit(started_at: partial.noon, referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", time: partial.noon, properties: { page: "/" })
      Ahoy::Event.create!(visit: visit, name: "Stretta click", time: partial.noon, properties: { score_id: 7 })
      row = create(:daily_stat, date: partial, human_visits: 1,
                   partner_page_visits: { "stretta" => 1 }, partner_converting_visits: { "stretta" => 1 },
                   partner_clicks_by_score: { "stretta" => { "7" => 2 } })
      expect(row.partner_day("stretta")).to be_nil

      2.times { described_class.aggregate_for!(partial) }

      expect(row.reload.partner_day("stretta")).to be_nil
      expect(row.partner_page_visits).to eq("smd" => 0, "stretta" => 1)
      expect(row.partner_converting_visits).to eq("smd" => 0, "stretta" => 1)
      expect(row.partner_clicks_by_score).to eq("smd" => {}, "stretta" => { "7" => 2 })
      expect(AffiliateBreakdown.new(today: partial.tomorrow).entries.fetch("Other pages").by_partner["stretta"]).to eq(1)
    end

    it "requires an explicit coverage start even if a future partner has an event name" do
      stub_const("Ahoy::Event::CLICK_EVENTS", Ahoy::Event::CLICK_EVENTS.merge("future" => "Future click"))
      visit = make_visit(referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", time: noon, properties: { page: "/" })

      described_class.aggregate_for!(date)

      row = DailyStat.find_by!(date: date)
      expect(row.partner_page_visits).not_to have_key("future")
      expect(row.partner_converting_visits).not_to have_key("future")
      expect(row.partner_clicks_by_score).not_to have_key("future")
      row.partner_page_visits["future"] = 0
      row.partner_converting_visits["future"] = 0
      row.partner_clicks_by_score["future"] = {}
      expect(row.partner_day("future")).to be_nil
    end

    it "does not mix cached counts from before aggregation with fresh visit and event data" do
      visit = make_visit(referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", time: noon, properties: { page: "/" })
      described_class.cache do
        expect(described_class.excluding_internal(Ahoy::Visit.where(started_at: date.all_day)).count).to eq(1)
        described_class.uncached(dirties: false) do
          another = make_visit(referring_domain: "example.org")
          Ahoy::Event.create!(visit: another, name: "$view", time: noon, properties: { page: "/" })
        end
        described_class.aggregate_for!(date)
      end

      expect(DailyStat.find_by!(date: date)).to have_attributes(visits: 2, human_visits: 2)
    end

    it "keeps independent page, click-visit and event counts on the same UTC day as AffiliateBreakdown" do
      smd = create(:score, :smd, price_usd: nil)
      stretta = create(:score, :stretta)
      free = create(:score)
      both, referral = 2.times.map { make_visit(referring_domain: "example.org") }
      late = date.end_of_day - 1.second
      other = make_visit(referring_domain: "example.org", started_at: late)
      Ahoy::Event.create!(visit: both, name: "$view", properties: { page: "/de/scores/#{smd.id}.html", title: "Legacy" }, time: noon)
      Ahoy::Event.create!(visit: both, name: "$view", properties: { page: "/scores/#{stretta.id}" }, time: noon)
      Ahoy::Event.create!(visit: both, name: "SMD click", properties: { score_id: smd.id }, time: noon)
      Ahoy::Event.create!(visit: both, name: "Stretta click", properties: { score_id: stretta.id }, time: noon)
      Ahoy::Event.create!(visit: referral, name: "$view", properties: { page: "/scores/#{free.id}" }, time: noon)
      2.times { Ahoy::Event.create!(visit: referral, name: "SMD click", properties: { score_id: smd.id }, time: noon) }
      Ahoy::Event.create!(visit: other, name: "$view", properties: { page: "/" }, time: late)
      Ahoy::Event.create!(visit: other, name: "SMD click", properties: { score_id: smd.id }, time: date.tomorrow.beginning_of_day)
      late_view = make_visit(referring_domain: "example.org", started_at: late)
      Ahoy::Event.create!(visit: late_view, name: "$view", properties: { page: "/" }, time: date.tomorrow.beginning_of_day)

      described_class.aggregate_for!(date)
      summary = described_class.where(date: date).summary
      expect(summary[:human_visits]).to eq(3)
      expect(DailyStat.find_by!(date: date).paths.values.sum).to eq(4)
      expect(summary[:partners]).to eq(
        "smd" => { days: 1, qualified_visits: 3, page_visits: 1, click_visits: 2, clicks: 3, page_share: 100.0 / 3, click_share: 200.0 / 3 },
        "stretta" => { days: 1, qualified_visits: 3, page_visits: 1, click_visits: 1, clicks: 1, page_share: 100.0 / 3, click_share: 100.0 / 3 }
      )
      breakdown = AffiliateBreakdown.new(today: date + 2)
      expect(breakdown.entries.values.sum(&:visits)).to eq(3)
      expect(breakdown.entries.values.sum(&:converting)).to eq(2)
      summary[:partners].each do |source, partner|
        expect(breakdown.entries.values.sum { |row| row.by_partner[source] }).to eq(partner[:click_visits])
        expect(breakdown.placements.values.sum { |counts| counts[source] }).to eq(partner[:clicks])
      end
    end

    it "combines integer and text IDs before JSON storage without treating other types as targets" do
      visit = make_visit(referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", properties: { page: "/" }, time: noon)
      invalid = [nil, true, false, 1.0, -1, 0, "1x", "1\u0000x", " 1", "+1", "01", "1.0", [1], 2**63, (2**63).to_s, "9" * 100]
      ids = [1, "1", 2**63 - 1, *invalid]
      ids.each { |id| Ahoy::Event.create!(visit: visit, name: "SMD click", properties: { score_id: id }, time: noon) }

      described_class.aggregate_for!(date)
      row = DailyStat.find_by!(date: date)
      expect(row.smd_clicks_by_score).to eq("1" => 2, (2**63 - 1).to_s => 1, "unknown" => invalid.size)
      expect(row.partner_clicks_by_score.fetch("smd")).to eq(row.smd_clicks_by_score)
      expect(row.total_clicks("smd")).to eq(ids.size)
    end

    it "preserves the historical page join without broadening the AffiliateBreakdown entry parser" do
      score = create(:score, :smd)
      visit = make_visit(referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", properties: { page: "/scores/#{score.id}.json" }, time: noon)

      described_class.aggregate_for!(date)

      expect(DailyStat.find_by!(date: date).smd_page_visits).to eq(1)
      expect(AffiliateBreakdown.new(today: date.tomorrow).entries.fetch("Other pages").visits).to eq(1)
    end

    context 'date scoping' do
      it 'does not pull in events from adjacent days' do
        v_today = make_visit(referring_domain: "google.com")
        Ahoy::Event.create!(visit: v_today, name: "$view", properties: { "page" => "/" }, time: noon)

        v_yesterday = make_visit(started_at: noon - 1.day)
        Ahoy::Event.create!(visit: v_yesterday, name: "$view", properties: { "page" => "/old" }, time: noon - 1.day)

        described_class.aggregate_for!(date)
        ds = DailyStat.find_by!(date: date)
        expect(ds.visits).to eq(1)
        expect(ds.paths).to eq("/" => 1)
      end
    end
  end

  describe '#total_clicks' do
    it 'sums values across the partner JSON' do
      ds = DailyStat.new(date: Date.new(2026, 8, 17), human_visits: 2, partner_page_visits: { "stretta" => 0 },
                         partner_converting_visits: { "stretta" => 2 }, partner_clicks_by_score: { "stretta" => { "1" => 5, "2" => 3 } })
      expect(ds.total_clicks("stretta")).to eq(8)
    end

    it 'falls back to the pre-split SMD column' do
      ds = DailyStat.new(date: DailyStat::REFERRER_CAPTURE_STARTED_ON, human_visits: 2, smd_page_visits: 0, human_converting_visits: 2,
                         smd_clicks_by_score: { "1" => 5, "2" => 3 })
      expect(ds.total_clicks("smd")).to eq(8)
    end

    it 'does not turn a missing measurement into zero' do
      expect(DailyStat.new.total_clicks("smd")).to be_nil
    end
  end

  describe '#partner_day' do
    it "ignores old backfilled zeroes, missing dates and dates before qualification" do
      row = DailyStat.new(date: Date.new(2026, 8, 12), human_visits: 3,
                          partner_page_visits: { "stretta" => 0 }, partner_converting_visits: { "stretta" => 0 },
                          partner_clicks_by_score: { "stretta" => {} })
      expect(row.total_clicks("stretta")).to be_nil
      row.date = Date.new(2026, 8, 17)
      expect(row.total_clicks("stretta")).to eq(0)
      row.date = nil
      expect(row.total_clicks("stretta")).to be_nil
      legacy = DailyStat.new(date: DailyStat::REFERRER_CAPTURE_STARTED_ON.yesterday, human_visits: 1,
                             smd_page_visits: 1, human_converting_visits: 0, smd_clicks_by_score: {})
      expect(legacy.partner_day("smd")).to be_nil
    end

    it 'reads numeric and malformed legacy keys without relabeling IDs or changing the stored map' do
      targets = { "7" => 3, "7x" => 3, (2**63).to_s => 4 }
      row = create(:daily_stat, date: DailyStat::REFERRER_CAPTURE_STARTED_ON, human_visits: 1,
                   smd_page_visits: 0, human_converting_visits: 1, smd_clicks_by_score: targets).reload

      expect(row.partner_day("smd").clicks_by_score).to eq("7" => 3, "unknown" => 7)
      expect(row.smd_clicks_by_score).to eq(targets)
    end

    it 'does not fill missing or malformed partner JSON with a legacy default' do
      row = DailyStat.new(date: DailyStat::REFERRER_CAPTURE_STARTED_ON, human_visits: 1, smd_page_visits: 0, human_converting_visits: 0,
                          partner_page_visits: { "smd" => 0 }, partner_converting_visits: { "smd" => 0 })
      [nil, {}, { "smd" => nil }, { "smd" => [] }, { "smd" => { "1" => "2" } }].each do |data|
        row.partner_clicks_by_score = data
        expect(row.partner_day("smd")).to be_nil
      end
    end
  end

  describe '#google_visits' do
    let(:referrers) do
      { "google.com" => 40, "google.de" => 5, "mail.google.com" => 3,
        "com.google.android.gm" => 2, "bing.com" => 9 }
    end

    it 'sums the Google search TLDs and ignores non-search Google hosts' do
      ds = DailyStat.new(human_visits: 100, referrers: referrers)
      expect(ds.google_visits).to eq(45)
    end

    it 'returns nil for a row from before referrer capture' do
      expect(DailyStat.new(human_visits: nil, referrers: referrers).google_visits).to be_nil
    end
  end

  describe 'smd_page_visits' do
    let(:date) { DailyStat::REFERRER_CAPTURE_STARTED_ON + 4 }
    let(:noon) { date.in_time_zone.change(hour: 12) }

    it 'counts distinct human visits that viewed a paid score page, ignoring free and non-score pages' do
      paid = create(:score, :smd)
      free = create(:score)
      visit = Ahoy::Visit.create!(started_at: noon, visit_token: SecureRandom.uuid,
                                  visitor_token: SecureRandom.uuid, referring_domain: "google.com")
      ["/scores/#{paid.id}", "/de/scores/#{paid.id}", "/scores/#{free.id}", "/pro/2026-sale"].each do |page|
        Ahoy::Event.create!(visit: visit, name: "$view", properties: { "page" => page }, time: noon)
      end

      described_class.aggregate_for!(date)

      expect(DailyStat.find_by!(date: date).smd_page_visits).to eq(1)
    end
  end

  describe '.in_window' do
    it 'spans exactly n calendar days ending today' do
      create(:daily_stat, date: Date.current - 7)
      edge = create(:daily_stat, date: Date.current - 6)

      expect(DailyStat.in_window(7)).to contain_exactly(edge)
    end
  end

  describe '.summary' do
    before { travel_to(Time.utc(2026, 12, 27, 12)) }

    it "retains small positive shares and averages before rendering" do
      create(:daily_stat, visits: 2500, human_visits: 1, smd_page_visits: 1, human_converting_visits: 1,
                          smd_clicks_by_score: { "7" => 1 })
      2.times { |i| create(:daily_stat, date: Date.yesterday - i, visits: 0, human_visits: 0) }
      summary = DailyStat.summary
      expect(summary).to include(avg_human: 1.0 / 3, human_share: 0.04)
    end

    it 'ignores unmeasured rows on both sides of every ratio and keeps SMD-only legacy days' do
      create(:daily_stat, date: Date.current, visits: 400, human_visits: 200, smd_page_visits: 50,
                          human_converting_visits: 6, smd_clicks_by_score: { "1" => 8 },
                          referrers: { "google.com" => 80, "bing.com" => 20 })
      create(:daily_stat, date: Date.current - 1, visits: 900, human_visits: nil, smd_page_visits: 50,
                          human_converting_visits: 10, smd_clicks_by_score: { "1" => 500 },
                          referrers: { "google.com" => 700 })

      summary = DailyStat.in_window(7).summary
      expect(summary).to include(days: 1, visits: 400, human_visits: 200, avg_human: 200, google_visits: 80, human_share: 50.0)
      expect(summary.keys).not_to include(:smd_page_visits, :smd_reach, :smd_clicks, :converting, :conversion_rate, :funnel_days)
      expect(summary[:partners]).to eq(
        "smd" => { days: 1, qualified_visits: 200, page_visits: 50, clicks: 8, click_visits: 6,
                   page_share: 25.0, click_share: 3.0 },
        "stretta" => { days: 0, qualified_visits: nil, page_visits: nil, clicks: nil, click_visits: nil,
                       page_share: nil, click_share: nil }
      )
    end

    it 'divides sums over complete days independently for each partner, including measured zeroes' do
      create(:daily_stat, date: Date.current, human_visits: 3, smd_page_visits: 1,
                          human_converting_visits: 1, smd_clicks_by_score: { "1" => 2 })
      create(:daily_stat, date: Date.current - 1, human_visits: 7,
                          partner_page_visits: { "smd" => 0, "stretta" => 0 },
                          partner_converting_visits: { "smd" => 0, "stretta" => 1 },
                          partner_clicks_by_score: { "smd" => {}, "stretta" => { "2" => 2 } })
      create(:daily_stat, date: Date.current - 2, human_visits: 50, smd_page_visits: 25, human_converting_visits: 9,
                          partner_page_visits: { "smd" => 25, "stretta" => 1 },
                          partner_converting_visits: { "smd" => 9 },
                          partner_clicks_by_score: { "stretta" => { "2" => 77 } })
      create(:daily_stat, date: Date.current - 3, human_visits: 0, smd_page_visits: 0, human_converting_visits: 0,
                          smd_clicks_by_score: {})
      create(:daily_stat, date: Date.current - 4, human_visits: 60, human_converting_visits: 4, smd_page_visits: nil)

      summary = DailyStat.in_window(7).summary
      expect(summary[:days]).to eq(5)
      expect(summary[:partners]).to eq(
        "smd" => { days: 3, qualified_visits: 10, page_visits: 1, clicks: 2, click_visits: 1,
                   page_share: 10.0, click_share: 10.0 },
        "stretta" => { days: 1, qualified_visits: 7, page_visits: 0, clicks: 2, click_visits: 1,
                       page_share: 0.0, click_share: 100.0 / 7 }
      )
    end

    it 'does not substitute zero for missing starts or missing referrer data' do
      create(:daily_stat, human_visits: 1, visits: nil, referrers: nil)
      expect(DailyStat.summary).to include(human_visits: 1, visits: nil, human_share: nil, google_visits: nil)
      expect(DailyStat.where(human_visits: nil).summary).to include(human_visits: nil, visits: nil, human_share: nil)
    end

    it 'distinguishes no measurement from an empty click map and a zero denominator' do
      create(:daily_stat, human_visits: 0, smd_page_visits: 0, human_converting_visits: 0, smd_clicks_by_score: {})
      create(:daily_stat, date: Date.yesterday, human_visits: 10, smd_page_visits: 2,
                          human_converting_visits: 1, smd_clicks_by_score: nil)
      expect(DailyStat.summary[:partners]["smd"]).to eq(days: 1, qualified_visits: 0, page_visits: 0,
                                                        clicks: 0, click_visits: 0, page_share: nil, click_share: nil)
    end
  end
end
