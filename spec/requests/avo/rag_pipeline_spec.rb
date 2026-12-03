require "rails_helper"

RSpec.describe "Avo Smart Search dashboard", type: :request do
  before do
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :user).and_return("admin")
    allow(Rails.application.credentials).to receive(:dig).with(:basic_auth, :password).and_return("secret")
  end

  def visit_dashboard
    get "/admin/rag_pipeline", headers: {
      "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("admin", "secret")
    }
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body)
  end

  it "shows loaded editions independently of each source's active catalogue and text preparation counts" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: {
      status: "ok", retrieval: { backend: "mLateOn", release: "test-release", editions: 17 }
    }.to_json)
    create(:score, source: "cpdl", rag_status: "templated", search_text: "new text")
    create(:score, source: "cpdl", rag_status: "indexed", search_text: "earlier text")
    create(:score, source: "cpdl", rag_status: "indexed", search_text: "\t\n\u00a0\u3000")
    create(:score, source: "cpdl", rag_status: "ready", search_text: nil)
    create(:score, source: "cpdl", rag_status: "ready", search_text: "text already present")
    create(:score, source: "cpdl", rag_status: "pending", search_text: "not eligible")
    create(:score, source: "cpdl", rag_status: "templated", search_text: "withdrawn", deleted_at: 1.day.ago)
    create(:score, source: "imslp", rag_status: "ready", search_text: "\u001c ")
    create(:score, source: "imslp", rag_status: "failed")
    create(:score, source: "imslp", extraction_status: "failed")
    create(:score, source: "smd", rag_status: "not_applicable")

    page = visit_dashboard
    expect(page.text).to include("17 editions in the loaded index", "mLateOn · test-release")
    expect(page.css("table tbody tr").map { |row| row.css("th, td").map(&:text) }).to eq([
      %w[cpdl 6 2 1 0], %w[imslp 3 0 1 1], %w[smd 1 0 0 0]
    ])
  end

  it "keeps an older service online without substituting a catalogue count" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_return(body: { status: "ok" }.to_json)
    expect(visit_dashboard.text).to include("Search service online", "Index size not reported")
  end

  it "keeps the preparation counts available when RAG is down" do
    stub_request(:get, "#{RagSearch::RAG_API_URL}/").to_timeout
    create(:score, source: "cpdl", rag_status: "failed")
    page = visit_dashboard
    expect(page.text).to include("Search service unavailable")
    expect(page.css("table tbody tr td").map(&:text)).to eq(%w[1 0 0 1])
  end
end
