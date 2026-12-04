require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "Avo Smart Search dashboard", type: :request do
  include ActiveRecord::Assertions::QueryAssertions

  before do
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :user).and_return("admin")
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :password).and_return("secret")
  end

  def visit_dashboard
    assert_no_queries_match(/\b(?:FROM|JOIN)\s+"?scores\b/i) do
      get "/admin/rag_pipeline", headers: {
        "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret")
      }
    end
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  it "shows coverage and total editions from the loaded release without querying the catalogue" do
    coverage = [ { source: nil, indexed: 2, active: 2 }, { source: "cpdl", indexed: 15, active: 20 },
                 { source: "imslp", indexed: 0, active: 1234 } ]
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: {
      status: "ok", retrieval: { backend: "mLateOn", release: "test-release", editions: 17, source_coverage: coverage }
    }.to_json)
    page = visit_dashboard
    expect(page.text).to include("Search service online", "Coverage by source", "Active at build")
    expect(page.css("dl > div").map { |pair| pair.css("dt, dd").map(&:text) }).to eq([
      [ "Editions in loaded index", "17" ], [ "Search engine", "mLateOn" ], [ "Loaded release", "test-release" ]
    ])
    expect(page.css("table tbody tr").map { |row| row.css("th, td").map(&:text) }).to eq([
      [ "Unspecified source", "2", "2", "100%" ], %w[cpdl 15 20 75%], %w[imslp 0 1,234 0%]
    ])
  end

  it "keeps an older service online without substituting a catalogue count" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: { status: "ok" }.to_json)
    page = visit_dashboard
    expect(page.text).to include("Search service online", "Not reported", "No breakdown reported for this release")
    expect(page.css("table")).to be_empty
  end

  it "still shows the v1 total without guessing per-source coverage" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: {
      status: "ok", retrieval: { backend: "mLateOn", release: "older", editions: 17 }
    }.to_json)
    page = visit_dashboard
    expect(page.css("dd").map(&:text)).to include("17", "older")
    expect(page.text).to include("No breakdown reported for this release", "activate a v2 mLateOn index")
    expect(page.css("table")).to be_empty
  end

  [ { indexed: 0 }, { indexed: 0, active: 0 }, { indexed: "0", active: 1 } ].each do |bad_counts|
    it "keeps the service status and index size visible with invalid counts #{bad_counts.inspect}" do
      rows = [ { source: "cpdl", indexed: 17, active: 20 }, { source: "imslp" }.merge(bad_counts) ]
      stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: {
        status: "ok", retrieval: { backend: "mLateOn", release: "test-release", editions: 17, source_coverage: rows }
      }.to_json)
      page = visit_dashboard
      expect(page.text).to include("Search service online", "Incomplete source data")
      expect(page.css("dd").map(&:text)).to include("17", "test-release")
      expect(page.css("table")).to be_empty
    end
  end

  it "reports an unavailable service without substituting a catalogue count" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_timeout
    page = visit_dashboard
    expect(page.text).to include("Search service unavailable", "Index details unavailable")
    expect(page.css("dl, table")).to be_empty
  end
end
