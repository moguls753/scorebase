require "rails_helper"
require "rake"

RSpec.describe "daily_stats:backfill" do
  let(:today) { Date.new(2027, 2, 1) }
  let(:days) { nil }

  around do |example|
    travel_to(today.noon) do
      Rake.with_application do
        Rake::Task.define_task(:environment)
        load Rails.root.join("lib/tasks/daily_stats.rake")
        example.run
      end
    end
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("DAYS").and_return(days)
  end

  it "leaves a pruned edge with afternoon data and the current partial day alone" do
    edge = today - AggregateDailyStatsJob::RETENTION_DAYS
    original = create(:daily_stat, date: edge, visits: 2, human_visits: 2)
    snapshot = original.attributes
    [edge, edge + 1, today.yesterday, today].each do |date|
      time = date.in_time_zone.change(hour: date == today ? 9 : 21)
      visit = Ahoy::Visit.create!(started_at: time, referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, name: "$view", properties: { page: "/" }, time: time)
    end
    previous = create(:daily_stat, date: edge + 2, visits: 7)

    expect { Rake::Task["daily_stats:backfill"].invoke }.to output(/2 re-aggregated, 197 skipped/).to_stdout

    expect(original.reload.attributes).to eq(snapshot)
    expect(previous.reload.visits).to eq(7)
    expect(DailyStat.order(:date).pluck(:date)).to eq([edge, edge + 1, edge + 2, today.yesterday])
  end

  it "keeps the same partner bases across a migrated SMD day, a measured zero and a click" do
    legacy = Date.new(2026, 8, 12)
    zero = Date.new(2026, 8, 17)
    clicked = zero.tomorrow
    [legacy, zero, clicked].each do |date|
      visit = Ahoy::Visit.create!(started_at: date.noon, referring_domain: "example.org")
      Ahoy::Event.create!(visit: visit, time: date.noon, name: "$view", properties: { page: "/" })
      next if date == zero

      event = date == legacy ? "SMD click" : "Stretta click"
      Ahoy::Event.create!(visit: visit, time: date.noon, name: event, properties: { score_id: 7 })
    end
    migrated = create(:daily_stat, date: legacy, visits: 1, human_visits: 1,
                      smd_page_visits: 0, human_converting_visits: 1, smd_clicks_by_score: { "7" => 1 },
                      partner_page_visits: { "smd" => 0 }, partner_converting_visits: { "smd" => 1 },
                      partner_clicks_by_score: { "smd" => { "7" => 1 } })
    DailyStat.aggregate_for!(zero)
    DailyStat.aggregate_for!(clicked)
    before = DailyStat.summary.fetch(:partners)
    expect(before.fetch("smd")).to include(days: 3, qualified_visits: 3, click_visits: 1, clicks: 1)
    expect(before.fetch("stretta")).to eq(days: 2, qualified_visits: 2, page_visits: 0, page_share: 0.0,
                                          click_visits: 1, clicks: 1, click_share: 50.0)

    expect { Rake::Task["daily_stats:backfill"].invoke }.to output(/3 re-aggregated, 196 skipped/).to_stdout

    expect(DailyStat.summary.fetch(:partners)).to eq(before)
    expect(migrated.reload.partner_page_visits).to eq("smd" => 0)
    expect(migrated.partner_converting_visits).to eq("smd" => 1)
    expect(migrated.partner_clicks_by_score).to eq("smd" => { "7" => 1 })
    expect(migrated.total_clicks("stretta")).to be_nil
    expect(DailyStat.find_by!(date: zero).total_clicks("stretta")).to eq(0)
  end

  context "with DAYS=1" do
    let(:days) { "1" }

    it "only targets yesterday" do
      expect(DailyStat).to receive(:aggregate_for!).once.with(today.yesterday).and_return(nil)
      expect { Rake::Task["daily_stats:backfill"].invoke }.to output(/0 re-aggregated, 1 skipped/).to_stdout
    end
  end

  ["", "0", "-1", "3x", "1.5", "200"].each do |value|
    context "with invalid DAYS=#{value.inspect}" do
      let(:days) { value }

      it "rejects the request before aggregating" do
        expect(DailyStat).not_to receive(:aggregate_for!)
        expect { Rake::Task["daily_stats:backfill"].invoke }.to raise_error(ArgumentError, /DAYS/)
      end
    end
  end
end
