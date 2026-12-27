require "rails_helper"

RSpec.describe "SmartSearch", type: :request do
  describe "GET /smart-search" do
    let(:query) { "easy bach for piano" }
    let(:rag_payload) {
      {
        "recommendations" => [
          { "score_id" => 101, "title" => "t", "explanation" => "e", "rank" => 1 }
        ],
        "summary" => "ok", "success" => true
      }
    }

    context "with blank query" do
      it "renders the empty form without consuming quota" do
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        get smart_search_path
        expect(response).to have_http_status(:ok)
      end

      it "prevents Turbo from spending quota by prefetching suggestions" do
        get smart_search_path

        suggestions = Nokogiri::HTML(response.body).css('a[href^="/smart-search?q="]')
        expect(suggestions).not_to be_empty
        expect(suggestions.map { |link| link["data-turbo-prefetch"] }).to all(eq("false"))
      end
    end

    context "language switches and prefetch" do
      [ ["", "/de", "en"], ["/de", "", "de"] ].each do |source, target, language|
        it "carries only the input from #{language} and can replay a cached result without running a search" do
          create(:smart_search_query, query: query, locale: language, rag_summary: "Cached in #{language}")
          expect(SmartSearchQuota).not_to receive(:try_consume!)
          expect(RagSearch).not_to receive(:smart_search)

          get "#{source}/smart-search", params: { q: query, refinement: "private", query_id: 123, token: "secret" }
          expect(response.body).to include("Cached in #{language}")
          links = Nokogiri::HTML(response.body).css(".language-selector a")
          draft_path = "#{target}/smart-search?#{ { draft: query }.to_query }"
          expect(links.map { |link| link["href"] }).to eq([draft_path, draft_path])
          expect(links.map { |link| link["data-turbo-prefetch"] }).to all(eq("false"))

          get draft_path
          expect(response).to have_http_status(:ok)
          html = Nokogiri::HTML(response.body)
          expect(html.at_css('input[name="q"]')["value"]).to eq(query)
          expect(html.at_css('form[method="get"]')["action"]).to eq("#{target}/smart-search")
          expect(html.at_css('meta[name="robots"]')["content"]).to include("noindex")
          expect(html.css("#results")).to be_empty
          expect(response.body).not_to include("Cached in #{language}")

          get html.at_css("header .language-selector a")["href"]
          expect(response.body).to include("Cached in #{language}")
        end
      end

      it "does not turn non-scalar inputs into a query or a new language link parameter" do
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        expect(RagSearch).not_to receive(:smart_search)
        get smart_search_path, params: { q: ["ignored"], draft: { token: "private" } }
        html = Nokogiri::HTML(response.body)
        expect(html.at_css('input[name="q"]')["value"]).to eq("")
        expect(html.at_css("header .language-selector a")["href"]).to eq("/de/smart-search")
      end

      it "does not spend quota or run a search on HEAD" do
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        expect(RagSearch).not_to receive(:smart_search)
        head smart_search_path(q: query, locale: :de)
        expect(response).to have_http_status(:ok)
      end

      it "does not spend quota or start a search on speculative GETs, even with no cache entry" do
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        expect(RagSearch).not_to receive(:smart_search)
        headers = %w[Sec-Purpose X-Sec-Purpose Purpose X-Moz].map { |header| { header => "prefetch" } }
        headers << { "Sec-Purpose" => "prefetch;prerender" }
        headers.each do |header|
          get smart_search_path(q: query, locale: :de), headers: header
          expect(response).to have_http_status(:no_content)
        end
      end

      it "runs an explicit scalar query on a cache miss even with an unrelated Firefox header and ignored draft" do
        expect(RagSearch).to receive(:smart_search).with(query).and_return(RagSearch::Result.new(rag_payload))
        get "/de/smart-search", params: { q: query, draft: "x" * 501, refinement: "x" * 301 }, headers: { "X-Moz" => "other" }
        expect(response).to have_http_status(:ok)
        expect(SmartSearchQuery.last.locale).to eq("de")
      end

      it "uses only a scalar draft when q is an array, even with no cache entry" do
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        expect(RagSearch).not_to receive(:smart_search)
        draft = "x" * SmartSearchQuery::MAX_QUERY_LENGTH
        get "/de/smart-search", params: { q: ["ignored"], draft: draft }
        expect(response).to have_http_status(:ok)
        html = Nokogiri::HTML(response.body)
        expect(html.at_css('input[name="q"]')["value"]).to eq(draft)
        expect(html.at_css("header .language-selector a")["href"]).to eq("/smart-search?draft=#{draft}")
        expect(html.css("#results")).to be_empty
      end

      it "rejects an oversized draft when a non-scalar q is discarded, before looking up or running a search" do
        expect(SmartSearchQuery).not_to receive(:recent_initial_for)
        expect(SmartSearchQuota).not_to receive(:try_consume!)
        expect(RagSearch).not_to receive(:smart_search)
        get smart_search_path, params: { q: ["x"], draft: "x" * 501 }
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "disables Turbo hover prefetch on suggestions and query-bearing teasers" do
        [smart_search_path, scores_path(q: query)].each do |path|
          get path
          links = Nokogiri::HTML(response.body).css('main a[href*="smart-search?q="]')
          expect(links).not_to be_empty
          expect(links.map { |link| link["data-turbo-prefetch"] }).to all(eq("false"))
        end
      end
    end

    context "happy path" do
      it "counts siblings outside the recommended scores for the parts badge" do
        score = create(:score, :stretta, group_key: "suite", is_group_representative: true)
        create(:score, :stretta, group_key: "suite")
        rag_payload["recommendations"].first["score_id"] = score.id
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        get smart_search_path(q: query)

        expect(Nokogiri::HTML(response.body).at_css(".mm-badge--parts").text.to_i).to eq(2)
      end

      it "consumes a quota slot, calls RAG, persists a SmartSearchQuery, and renders results" do
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect {
          get smart_search_path(q: query)
        }.to change { SmartSearchQuery.count }.by(1)
          .and change { SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i }.from(0).to(1)

        record = SmartSearchQuery.last
        expect(record.query).to eq(query)
        expect(record.query_type).to eq("initial")
        expect(record.score_ids).to eq([101])
        expect(record.ip_hash).to be_present
        expect(response).to have_http_status(:ok)
      end
    end

    context "when RagSearch raises" do
      it "refunds the slot and renders the rag_error response" do
        allow(RagSearch).to receive(:smart_search).and_raise(StandardError, "boom")

        expect {
          get smart_search_path(q: query)
        }.not_to change { SmartSearchQuery.count }

        expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i).to eq(0)
        expect(response).to have_http_status(:service_unavailable)
      end
    end

    context "when persistence fails" do
      it "refunds the slot" do
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))
        allow(SmartSearchQuery).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(SmartSearchQuery.new))

        expect {
          get smart_search_path(q: query)
        }.not_to change { SmartSearchQuery.count }

        expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i).to eq(0)
      end
    end

    context "when at the daily cap" do
      it "returns 429 and renders quota_exhausted" do
        SmartSearchUsage.create!(date: SmartSearchUsage.utc_today, count: SmartSearchUsage::DEFAULT_CAP)
        get smart_search_path(q: query)
        expect(response).to have_http_status(:too_many_requests)
      end
    end

    context "recent-query replay" do
      it "renders cached results without consuming a slot or calling RagSearch" do
        cached = create(:smart_search_query, query: query, created_at: 30.minutes.ago)
        expect(RagSearch).not_to receive(:smart_search)

        expect {
          get smart_search_path(q: "  Easy Bach For Piano  ")
        }.not_to change { SmartSearchQuery.count }

        expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).count).to eq(0)
        expect(response).to have_http_status(:ok)
      end

      it "does not cache an answer from a request started before index cutover" do
        Dir.mktmpdir do |dir|
          marker = File.join(dir, "cutover")
          stub_const("SmartSearchQuery::CACHE_CUTOVER_FILE", marker)
          start = Time.current.change(usec: 0)
          travel_to(start)
          allow(RagSearch).to receive(:smart_search) do
            FileUtils.touch(marker, mtime: (start + 1.second).to_time)
            travel_to(start + 2.seconds)
            RagSearch::Result.new(rag_payload)
          end
          get smart_search_path(q: query)
          expect(response).to have_http_status(:ok)
          expect(SmartSearchQuery.recent_initial_for(query)).to be_nil
          get smart_search_path(q: query)
          expect(SmartSearchQuery.recent_initial_for(query)).to be_present
        ensure
          travel_back
        end
      end

      it "does NOT match an old row" do
        create(:smart_search_query, query: query, created_at: 8.hours.ago)
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect {
          get smart_search_path(q: query)
        }.to change { SmartSearchQuery.count }.by(1)
      end

      it "does NOT match a row with error set" do
        create(:smart_search_query, query: query, error: "RAG down", created_at: 30.minutes.ago)
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect {
          get smart_search_path(q: query)
        }.to change { SmartSearchQuery.count }.by(1)
      end

      it "does NOT match a row from a different locale" do
        create(:smart_search_query, query: query, locale: "de", created_at: 30.minutes.ago)
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect {
          get smart_search_path(q: query)
        }.to change { SmartSearchQuery.count }.by(1)
      end
    end

    context "input length cap" do
      it "rejects queries over 500 chars without consuming a slot" do
        expect(RagSearch).not_to receive(:smart_search)
        get smart_search_path(q: "x" * 501)
        expect(response).to have_http_status(:unprocessable_entity)
        expect(SmartSearchQuery.count).to eq(0)
        expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).count).to eq(0)
      end
    end

    context "per-IP throttle" do
      let(:current_ip_hash) {
        salt = Digest::SHA256.hexdigest("smart_search_ip|#{Rails.application.secret_key_base}")
        Digest::SHA256.hexdigest("#{salt}|127.0.0.1")
      }

      it "returns 429 and renders per_ip_limit_reached when prior successful queries fill the per-IP cap in last 24h" do
        SmartSearchQuota::PER_IP_DAILY_LIMIT.times do |i|
          create(:smart_search_query,
                 query: "prev #{i}",
                 ip_hash: current_ip_hash,
                 created_at: 1.hour.ago)
        end
        expect(RagSearch).not_to receive(:smart_search)

        get smart_search_path(q: "another query")

        expect(response).to have_http_status(:too_many_requests)
        expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).count).to eq(0)
      end

      it "passes through when prior queries have error set" do
        SmartSearchQuota::PER_IP_DAILY_LIMIT.times do |i|
          create(:smart_search_query,
                 query: "errored #{i}",
                 ip_hash: current_ip_hash,
                 error: "RAG down",
                 created_at: 1.hour.ago)
        end
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect { get smart_search_path(q: "fresh query") }.to change { SmartSearchQuery.count }.by(1)
        expect(response).to have_http_status(:ok)
      end

      it "is per-IP, not global — a different ip_hash still passes" do
        5.times do |i|
          create(:smart_search_query,
                 query: "other ip #{i}",
                 ip_hash: Digest::SHA256.hexdigest("different|#{i}"),
                 created_at: 1.hour.ago)
        end
        allow(RagSearch).to receive(:smart_search).and_return(RagSearch::Result.new(rag_payload))

        expect { get smart_search_path(q: query) }.to change { SmartSearchQuery.count }.by(1)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "POST /smart-search/feedback" do
    let(:query_record) { create(:smart_search_query) }

    it "creates a feedback row and returns Turbo Stream by default" do
      expect {
        post feedback_smart_search_path,
          params: { query_id: query_record.id, verdict: "good", comment: "nice" },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change { SmartSearchFeedback.count }.by(1)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    end

    it "returns JSON when requested" do
      post feedback_smart_search_path,
        params: { query_id: query_record.id, verdict: "good" },
        headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({ "ok" => true })
    end

    it "rejects an invalid verdict" do
      post feedback_smart_search_path,
        params: { query_id: query_record.id, verdict: "weird" },
        headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "treats a duplicate vote from the same hash as idempotent success" do
      create(:smart_search_feedback, smart_search_query: query_record,
             ip_hash: (
               salt = Digest::SHA256.hexdigest("smart_search_ip|#{Rails.application.secret_key_base}")
               Digest::SHA256.hexdigest("#{salt}|127.0.0.1")
             ))

      expect {
        post feedback_smart_search_path,
          params: { query_id: query_record.id, verdict: "bad" },
          headers: { "Accept" => "application/json" }
      }.not_to change { SmartSearchFeedback.count }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({ "ok" => true })
    end

    it "allows two different hashes to vote on the same query" do
      other_hash = Digest::SHA256.hexdigest("other|9.9.9.9")
      create(:smart_search_feedback, smart_search_query: query_record, ip_hash: other_hash)

      expect {
        post feedback_smart_search_path,
          params: { query_id: query_record.id, verdict: "good" },
          headers: { "Accept" => "application/json" }
      }.to change { SmartSearchFeedback.count }.by(1)

      expect(response).to have_http_status(:ok)
    end

    it "handles a duplicate-feedback race idempotently (no 500, success response)" do
      allow_any_instance_of(SmartSearchFeedback).to receive(:save).and_raise(ActiveRecord::RecordNotUnique)

      post feedback_smart_search_path,
        params: { query_id: query_record.id, verdict: "good" },
        headers: { "Accept" => "application/json" }

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)).to eq({ "ok" => true })
    end
  end

  describe "POST /smart-search/refine" do
    let(:parent) { create(:smart_search_query) }

    let(:refined_payload) {
      {
        "recommendations" => [
          { "score_id" => 999, "title" => "Notebook", "explanation" => "Genuinely beginner.", "rank" => 1 }
        ],
        "summary" => "Easier picks.", "success" => true
      }
    }

    it "creates a refinement, returns Turbo Stream with replace+remove targets" do
      allow(RagSearch).to receive(:smart_refine).and_return(RagSearch::Result.new(refined_payload))

      expect {
        post refine_smart_search_path,
          params: { parent_query_id: parent.id, refinement: "for a 6-year-old" },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.to change { SmartSearchQuery.refinement.count }.by(1)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      expect(response.body).to include('action="replace"')
      expect(response.body).to include('target="results"')
      expect(response.body).to include('action="remove"')
      expect(response.body).to include('target="refine-form"')
    end

    it "rejects 422 when parent is itself a refinement" do
      refinement_parent = create(:refinement_query, parent_query: parent)
      post refine_smart_search_path,
        params: { parent_query_id: refinement_parent.id, refinement: "again" }
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "rejects 422 when parent already has a refinement" do
      create(:refinement_query, parent_query: parent)
      post refine_smart_search_path,
        params: { parent_query_id: parent.id, refinement: "second" }
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "rejects 422 when parent is not refinable (no rag_recommendations)" do
      bad_parent = create(:smart_search_query, rag_recommendations: [], rag_summary: nil)
      post refine_smart_search_path,
        params: { parent_query_id: bad_parent.id, refinement: "x" }
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "returns 422 with no quota consumed for blank refinement" do
      expect {
        post refine_smart_search_path,
          params: { parent_query_id: parent.id, refinement: "" },
          headers: { "Accept" => "text/vnd.turbo-stream.html" }
      }.not_to change { SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i }

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "does not charge for or send a non-scalar refinement" do
      expect(SmartSearchUsage).not_to receive(:try_consume!)
      expect(RagSearch).not_to receive(:smart_refine)
      post refine_smart_search_path, params: { parent_query_id: parent.id, refinement: ["ignored"] }
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "rejects refinement over 300 chars without consuming quota" do
      expect {
        post refine_smart_search_path,
          params: { parent_query_id: parent.id, refinement: "x" * 301 }
      }.not_to change { SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i }

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "refunds the slot when RagSearch.smart_refine raises" do
      allow(RagSearch).to receive(:smart_refine).and_raise(StandardError, "boom")

      expect {
        post refine_smart_search_path,
          params: { parent_query_id: parent.id, refinement: "real" }
      }.not_to change { SmartSearchQuery.refinement.count }

      expect(SmartSearchUsage.where(date: SmartSearchUsage.utc_today).pick(:count).to_i).to eq(0)
      expect(response).to have_http_status(:service_unavailable)
    end
  end

  describe "GET /search/ai (legacy redirect)" do
    it "permanently redirects to /smart-search" do
      get "/search/ai"
      expect(response).to have_http_status(:moved_permanently)
      expect(response.headers["Location"]).to end_with("/smart-search")
    end

    it "preserves locale prefix on redirect" do
      get "/de/search/ai"
      expect(response).to have_http_status(:moved_permanently)
      expect(response.headers["Location"]).to end_with("/de/smart-search")
    end
  end
end
