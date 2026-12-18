require "rails_helper"

RSpec.describe AffiliateBreakdown do
  let(:today) { Date.new(2026, 11, 10) }
  let(:time) { today.yesterday.noon }
  subject(:report) { described_class.new(today: today) }

  def visit(at: time, domain: "google.com")
    Ahoy::Visit.create!(started_at: at, referring_domain: domain)
  end

  def event(session, name, at: time, **properties)
    Ahoy::Event.create!(visit: session, name: name, time: at, properties: properties)
  end

  it "attributes a visit to the first view by time then ID, even when the purchased score differs" do
    band = create(:score, :stretta, smd_category: "Concert Band")
    other = create(:score, :smd)
    session = visit
    event(session, "$view", page: "/scores/#{other.id}", at: time + 1.minute)
    event(session, "$view", page: "/de/scores/#{band.id}")
    event(session, "$view", page: "/")
    event(session, "SMD click", score_id: other.id, placement: "mobile")
    event(session, "SMD click", score_id: other.id, placement: "mobile")
    event(session, "Stretta click", score_id: band.id)

    expect(report.entries.keys).to eq([ "Stretta Music · Concert Band" ])
    row = report.entries.values.first
    expect(row.visits).to eq(1)
    expect(row.converting).to eq(1)
    expect(row.by_partner).to eq("smd" => 1, "stretta" => 1)
    expect(report.placements).to eq("Mobile button" => { "smd" => 2 }, "Unknown" => { "stretta" => 1 })
  end

  it "recognizes English and German .html score entries without accepting other formats" do
    score = create(:score, :smd, smd_category: "SATB Choir")
    event(visit, "$view", page: "/scores/#{score.id}.html")
    event(visit, "$view", page: "/de/scores/#{score.id}.html")
    event(visit, "$view", page: "/scores/#{score.id}.json")

    expect(report.entries.fetch("Sheet Music Direct · Choir").visits).to eq(2)
    expect(report.entries.fetch("Other pages").visits).to eq(1)
  end

  it "keeps missing scores and legacy placements separate from non-score pages" do
    session = visit
    event(session, "$view", page: "/scores/999999")
    event(session, "SMD click", placement: "unrecognized")
    event(visit, "$view", page: "/composers")
    event(visit, "$view", page: "/scores/#{create(:score, :cpdl).id}")

    expect(report.entries.keys).to contain_exactly("Unknown", "Other pages", "Free score")
    expect(report.entries.fetch("Unknown").converting).to eq(1)
    expect(report.placements.keys).to eq([ "Unknown" ])
  end

  it "uses 28 complete days and the daily external referrer and same-day view rules" do
    first = (today - 28).beginning_of_day
    event(visit(at: first), "$view", page: "/", at: first)
    event(visit(at: first - 1.second), "$view", page: "/", at: first - 1.second)
    event(visit(at: today.noon), "$view", page: "/", at: today.noon)
    event(visit(domain: nil), "$view", page: "/")
    event(visit(domain: "scorebase.org"), "$view", page: "/")
    event(visit, "SMD click")
    event(visit(at: time - 1.day), "$view", page: "/")
    session = visit(at: first)
    event(session, "$view", page: "/", at: first)
    event(session, "SMD click", at: first + 1.day)

    expect(report.entries.fetch("Other pages").visits).to eq(2)
    expect(report.placements).to be_empty
  end
end
