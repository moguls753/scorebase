require "rails_helper"
require "active_record/testing/query_assertions"

RSpec.describe "Ahoy tracking", type: :request do
  include ActiveRecord::Assertions::QueryAssertions

  let(:headers) do
    { "HTTP_USER_AGENT" => "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0 Safari/537.36" }
  end

  let(:smd) { create(:score, :smd) }
  let(:stretta) { create(:score, :stretta) }
  let(:free_score) { create(:score, :pdmx) }

  # The old Beacon client serializes a batch into a single form field.
  def track_view(properties)
    events = [{ name: "$view", properties: properties, time: Time.current.iso8601, id: SecureRandom.uuid }]
    post "/_internal/events", params: { events_json: events.to_json }, headers: headers
  end

  # Cloudflare's CF-Device-Type says "mobile"; device_detector says "smartphone".
  # Only the latter was mapped, so every phone was silently bucketed as desktop.
  {
    "mobile" => "mobile", "tablet" => "tablet", "desktop" => "desktop"
  }.each do |cf_value, expected|
    it "buckets Cloudflare's #{cf_value.inspect} device header as #{expected}" do
      track_view({ "page" => "/" }.tap { headers["HTTP_CF_DEVICE_TYPE"] = cf_value })

      expect(Ahoy::Visit.last.device_type).to eq(expected)
    end
  end

  it "records the browser-supplied hostname as the visit's referring_domain" do
    expect { track_view("page" => "/scores/1", "referring_domain" => "google.com") }
      .to change { Ahoy::Visit.count }.by(1)

    expect(Ahoy::Visit.last.referring_domain).to eq("google.com")
  end

  it "normalizes a www-prefixed hostname" do
    track_view("page" => "/", "referring_domain" => "www.google.com")

    expect(Ahoy::Visit.last.referring_domain).to eq("google.com")
  end

  it "never persists a full referrer URL or landing page" do
    track_view("page" => "/", "referring_domain" => "google.com")

    visit = Ahoy::Visit.last
    expect(visit.referrer).to be_nil
    expect(visit.landing_page).to be_nil
    expect(visit.ip).to be_nil
  end

  it "keeps the hostname out of the persisted event properties" do
    track_view("page" => "/scores/1", "referring_domain" => "google.com")

    expect(Ahoy::Event.last.properties).to eq("page" => "/scores/1")
  end

  it "leaves referring_domain nil when there is no referrer" do
    track_view("page" => "/")

    expect(Ahoy::Visit.last.referring_domain).to be_nil
  end

  it "ignores a garbage referring_domain without failing the request" do
    track_view("page" => "/", "referring_domain" => "https://evil.com/search?q=secret token")

    expect(response).to have_http_status(:ok)
    visit = Ahoy::Visit.last
    expect(visit.referring_domain).to be_nil
    expect(visit.referrer).to be_nil
  end

  it "attaches a later event to the pageview's visit instead of creating a second one" do
    track_view("page" => "/scores/1", "referring_domain" => "google.com")

    events = [{ name: "SMD click", properties: { "score_id" => smd.id }, time: Time.current.iso8601, id: SecureRandom.uuid }]
    expect { post "/_internal/events", params: { events_json: events.to_json }, headers: headers }
      .not_to change { Ahoy::Visit.count }

    expect(Ahoy::Visit.last.events.pluck(:name)).to contain_exactly("$view", "SMD click")
  end

  context "with concurrent SQLite writers" do
    self.use_transactional_tests = false

    it "keeps both concurrent saves but marks the existing visit just once" do
      score = create(:score)
      headers["HTTP_USER_AGENT"] += " ConcurrentSave/1.0"
      track_view("page" => "/")
      visit = Ahoy::Visit.find_by!(user_agent: headers["HTTP_USER_AGENT"])
      events = [{ name: "Saved scores", properties: { action: "add", score_id: score.id } }]
      gate = Queue.new
      writers = 2.times.map do
        Thread.new do
          session = ActionDispatch::Integration::Session.new(Rails.application)
          gate.pop
          session.post("/_internal/events", params: { events: events }, headers: headers, as: :json)
        end
      end
      gate.close
      expect(writers.map(&:value)).to eq([200, 200])
      expect(SavedScoreAdd.where(score_id: score.id).sole.total).to eq(2)
      expect(SavedScoreVisit.sole.visit_id).to eq(visit.id)
    ensure
      writers&.each(&:join)
      SavedScoreAdd.where(score_id: score.id).delete_all if score
      Ahoy::Event.where(visit: visit).delete_all if visit
      visit&.delete
      score&.delete
    end

    it "records a score GET's increment while an event POST holds the write lock" do
      score = create(:score, :pdmx)
      headers["HTTP_USER_AGENT"] += " Concurrent/1.0"
      updating = Queue.new
      score_get = nil

      # Let the POST finish only once SQLite starts the GET's UPDATE on another connection.
      after_lookup = lambda do |event|
        next unless event.payload[:name] == "Ahoy::Visit Load"

        expect(event.payload[:connection]).to be_transaction_open
        score_get = Thread.new do
          Score.with_connection do |db|
            db.raw_connection.trace { |sql| updating << true if sql.start_with?('UPDATE "scores"') }
            ActionDispatch::Integration::Session.new(Rails.application).get("/scores/#{score.id}", headers: headers)
          ensure
            db.raw_connection.trace
          end
        end
        raise "GET did not attempt the increment" unless updating.pop(timeout: 10)
      end
      ActiveSupport::Notifications.subscribed(after_lookup, "sql.active_record") do
        track_view("page" => "/scores/#{score.id}")
      end

      expect(response).to have_http_status(:ok)
      expect(score_get.value).to eq(200)
      expect(score.reload.views).to eq(1)
      expect(Ahoy::Visit.sole.events.sole.name).to eq("$view")
    ensure
      score_get&.join
      visits = Ahoy::Visit.where(user_agent: headers["HTTP_USER_AGENT"])
      Ahoy::Event.where(visit: visits).delete_all
      visits.delete_all
      score&.delete
    end
  end

  it "does not update visits or read event history or the catalogue for ordinary views" do
    assert_no_queries_match(/\b(?:(?:FROM|JOIN)\s+"?(?:ahoy_events|scores)|UPDATE\s+"?ahoy_visits)\b/i) do
      2.times { track_view("page" => "/scores/1", "referring_domain" => "source.test") }
      headers["REMOTE_ADDR"] = "192.0.2.1"
      2.times { track_view("page" => "/scores/2") }
    end
    expect(Ahoy::Event.count).to eq(4)
  end

  it "can move the start back in a batch without upgrading a direct first view" do
    freeze_time
    events = [
      { name: "$view", properties: { page: "/" } },
      { name: "$view", properties: { page: "/about", referring_domain: "other.test" }, time: 1.second.ago.to_f }
    ]
    post "/_internal/events", params: { events: events }, headers: headers, as: :json
    visit = Ahoy::Visit.sole
    expect(visit.referring_domain).to be_nil
    expect(visit.started_at).to eq(1.second.ago)
    expect(visit.events.order(:id).pluck(:time)).to eq([Time.current, 1.second.ago])
  end

  context "with events sent around UTC midnight" do
    let(:midnight) { Time.utc(2026, 9, 2) }
    let(:entry) do
      { name: "$view", time: midnight.to_f - 1, properties: { page: "/de/scores/#{free_score.id}", referring_domain: "search.test" } }
    end
    let(:click) { { name: "SMD click", time: midnight.to_f, properties: { score_id: smd.id } } }
    let(:follow_up) do
      { name: "$view", time: midnight.to_f + 1, properties: { page: "/de/scores/#{stretta.id}", referring_domain: "search.test" } }
    end

    before { travel_to midnight + 2.seconds }

    def send_event(event)
      post "/_internal/events", params: { events: [event] }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
    end

    [false, true].each do |delayed|
      order = delayed ? "reversed" : "normal"

      it "preserves the free entry and same-day conversion with #{order} view delivery" do
        send_event(entry) unless delayed
        send_event(name: "$view", time: midnight.to_f - 0.5, properties: { page: "/de/scores/#{smd.id}", referring_domain: "search.test" })
        send_event(entry) if delayed
        send_event(click.merge(time: midnight.to_f - 0.25))

        visit = Ahoy::Visit.sole
        expect(visit.started_at).to eq(midnight - 1.second)
        expect(visit.events.order(:time).pluck(:time)).to eq([midnight - 1, midnight - 0.5, midnight - 0.25])
        report = AffiliateBreakdown.new
        expect(report.entries.keys).to eq(["Free score"])
        expect(report.entries.fetch("Free score").converting).to eq(1)
      end

      it "does not qualify a next-day click with #{order} delivery" do
        send_event(entry) unless delayed
        send_event(click)
        send_event(entry) if delayed

        visit = Ahoy::Visit.sole
        expect(visit.started_at).to eq(midnight - 1.second)
        expect(visit.events.order(:time).pluck(:name, :time)).to eq([["$view", midnight - 1], ["SMD click", midnight]])
        [Date.yesterday, Date.current].each { |date| DailyStat.aggregate_for!(date) }
        stat = DailyStat.sole
        expect(stat).to have_attributes(date: Date.yesterday, human_visits: 1)
        expect(stat.total_clicks("smd")).to eq(0)
        expect(AffiliateBreakdown.new(today: Date.tomorrow).placements).to be_empty
      end
    end

    %i[entry click follow_up].permutation.each do |order|
      %w[smd stretta].product(%i[individual batch]).each do |source, delivery|
        it "keeps the #{source} click on the entry day (#{delivery}: #{order.join(', ')})" do
          name, target = source == "smd" ? ["SMD click", smd] : ["Stretta click", stretta]
          properties = { score_id: target.id, page_score_id: free_score.id, placement: "edition_hero" }
          earlier_click = { name: name, time: midnight.to_f - 0.25, properties: properties }
          events = { entry: entry, click: earlier_click, follow_up: follow_up }.values_at(*order)
          if delivery == :batch
            post_beacon("/ahoy/events", events_json: events.to_json)
            expect(response).to have_http_status(:ok)
          else
            events.each { |event| send_event(event) }
          end

          visit = Ahoy::Visit.sole
          expect(visit).to have_attributes(started_at: midnight - 1, referring_domain: "search.test")
          expect(visit.events.order(:time).pluck(:name, :time)).to eq([
            ["$view", midnight - 1], [name, midnight - 0.25], ["$view", midnight + 1]
          ])
          DailyStat.aggregate_for!(Date.yesterday)
          expect(DailyStat.sole.total_clicks(source)).to eq(1)
          expect(AffiliateBreakdown.new.entries.fetch("Free score").by_partner).to eq(source => 1)
        end
      end
    end

    it "keeps a genuine next-day click out of the entry day even when the follow-up arrives first" do
      [follow_up, click, entry].each { |event| send_event(event) }

      visit = Ahoy::Visit.sole
      expect(visit.started_at).to eq(midnight - 1)
      expect(visit.events.order(:id).pluck(:time)).to eq([midnight + 1, midnight, midnight - 1])
      DailyStat.aggregate_for!(Date.yesterday)
      expect(DailyStat.sole.total_clicks("smd")).to eq(0)
      expect(AffiliateBreakdown.new(today: Date.tomorrow).placements).to be_empty
    end

    it "only moves the start for a valid view within Ahoy's clock window" do
      events = [
        entry.merge(time: Time.current.to_f),
        entry.merge(time: 61.seconds.ago.iso8601),
        entry.merge(time: 1.second.from_now.to_f),
        entry.merge(time: "invalid"),
        entry.merge(time: 20.seconds.ago.to_f, properties: { page: "/admin" }),
        click.merge(time: 10.seconds.ago.to_f)
      ]
      post_beacon("/ahoy/events", events_json: events.to_json)
      visit = Ahoy::Visit.sole
      expect(visit.started_at).to eq(Time.current)
      expect(visit.events.order(:id).pluck(:name, :time)).to eq([["$view", Time.current]] * 4 + [["SMD click", 10.seconds.ago]])
    end

    it "keeps only trusted click times without rewriting the visit or shifting the next view in a batch" do
      travel_to Date.current.noon
      send_event(entry.merge(time: Time.current.to_f))
      events = [
        click.merge(time: 1.minute.ago.iso8601),
        click.merge(time: 61.seconds.ago.iso8601),
        click.merge(time: 1.second.from_now.to_f),
        click.merge(time: "invalid"),
        click.except(:time),
        click.merge(time: 30.seconds.ago.to_f, properties: { score_id: stretta.id })
      ]
      assert_no_queries_match(/UPDATE "ahoy_(?:visits|events)"/) do
        post_beacon("/ahoy/events", events_json: events.to_json)
      end
      expect(Ahoy::Visit.sole.started_at).to eq(Time.current)
      expect(Ahoy::Event.where(name: "SMD click").order(:id).pluck(:time)).to eq([1.minute.ago] + [Time.current] * 4)

      batch = [click.merge(time: 20.seconds.ago.to_f), follow_up.merge(time: 10.seconds.ago.to_f)]
      post_beacon("/ahoy/events", events_json: batch.to_json)
      visit = Ahoy::Visit.sole
      expect(visit.started_at).to eq(10.seconds.ago)
      expect(visit.events.order(:id).last(2).map(&:time)).to eq([20.seconds.ago, 10.seconds.ago])
    end
  end

  context "when a non-view arrives before the landing view" do
    let(:click) { { name: "SMD click", properties: { score_id: smd.id, referring_domain: "ignored.test" } } }
    let(:landing) { { name: "$view", properties: { page: "/scores/#{smd.id}", referring_domain: "www.search.test" } } }

    it "attributes a delayed first view, not the click, and keeps both in the same-day funnel" do
      travel_to Date.new(2026, 9, 1).noon
      post "/_internal/events", params: { events: [click] }, headers: headers, as: :json
      expect(Ahoy::Visit.sole.referring_domain).to be_nil
      assert_queries_match(/UPDATE "ahoy_visits"/, count: 1) do
        post "/_internal/events", params: { events: [landing.merge(time: 1.second.ago.to_f)] }, headers: headers, as: :json
      end

      visit = Ahoy::Visit.sole
      expect(visit).to have_attributes(referring_domain: "search.test", started_at: 1.second.ago)
      expect(visit.events.order(:id).pluck(:name)).to eq(["SMD click", "$view"])
      expect(visit.events.last.properties).to eq("page" => "/scores/#{smd.id}")
      DailyStat.aggregate_for!(Date.current)
      stat = DailyStat.find_by!(date: Date.current)
      expect([stat.human_visits, stat.total_clicks("smd")]).to eq([1, 1])
      expect(AffiliateBreakdown.new(today: Date.tomorrow).entries.values.sum(&:converting)).to eq(1)
    end

    it "uses the first accepted view in a legacy batch after a format switch" do
      switch = { name: "Stretta format switch", properties: { direction: "print_to_download" } }
      invalid = { name: "$view", properties: { page: "/admin", referring_domain: "ignored.test" } }
      post_beacon("/ahoy/events", events_json: [switch, invalid, landing, click].to_json)
      expect(Ahoy::Visit.sole.referring_domain).to eq("search.test")
      expect(Ahoy::Event.order(:id).pluck(:name)).to eq(["Stretta format switch", "$view", "SMD click"])
    end

    [nil, "scorebase.org", "first.test"].each do |domain|
      it "keeps the first view's source (#{domain || 'direct'}) despite a later external host" do
        freeze_time
        post "/ahoy/events", params: click, headers: headers
        track_view("page" => "/", "referring_domain" => domain)
        events = [landing, landing.merge(time: 1.minute.ago.iso8601)]
        post "/_internal/events", params: { events: events }, headers: headers, as: :json
        expect(Ahoy::Visit.sole).to have_attributes(referring_domain: domain, started_at: 1.minute.ago)
        expect(Ahoy::Event.count).to eq(4)
      end
    end
  end

  it "records an internal referral as scorebase.org so DailyStat can exclude it" do
    track_view("page" => "/scores/1", "referring_domain" => "scorebase.org")

    DailyStat.aggregate_for!(Date.current)

    stat = DailyStat.find_by!(date: Date.current)
    expect(Ahoy::Visit.last.referring_domain).to eq("scorebase.org")
    expect(stat.visits).to eq(0)
    expect(stat.referrers).to eq({})
  end

  def capture_log
    output = StringIO.new
    logger = ActiveSupport::Logger.new(output)
    Rails.logger.broadcast_to(logger)
    yield
    output.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  def post_beacon(path, fields)
    body = fields.map { |key, value| "--example\r\nContent-Disposition: form-data; name=\"#{key}\"\r\n\r\n#{value}\r\n" }.join
    post path, params: "#{body}--example--\r\n", headers: headers.merge("Content-Type" => "multipart/form-data; boundary=example")
  end

  let(:marker) { "SYNTHETICTAIL" }
  let(:legacy_view) do
    { name: "$view", id: marker, time: 10.seconds.ago.iso8601,
      properties: { page: "/de/scores/23.html/", referring_domain: "WWW.Google.DE", title: marker,
                    url: "https://example.test/scores/23?q=#{marker}##{marker}", extra: { private: marker } } }
  end
  let(:visit_fields) do
    { visit_token: marker, visitor_token: marker, referrer: "https://example.test/#{marker}",
      landing_page: "/?utm_medium=#{marker}", utm_campaign: marker, utm_content: marker, utm_source: marker, utm_term: marker,
      platform: marker, os_version: marker, app_version: marker, extra: marker }
  end

  %w[/_internal /ahoy].each do |prefix|
    context prefix do
      let(:path) { "#{prefix}/events?probe=#{marker}" }

      %i[json beacon legacy raw].each do |transport|
        it "limits #{transport} event and visit fields before storage and logging" do
          headers.merge!("Ahoy-Visit" => marker, "Ahoy-Visitor" => marker, "CF-IPCountry" => marker,
                         "Referer" => "https://example.test/?q=#{marker}")
          log = capture_log do
            case transport
            when :json
              post path, params: visit_fields.merge(events: [legacy_view]), headers: headers, as: :json
            when :beacon
              post_beacon(path, visit_fields.merge(events_json: [legacy_view].to_json))
            when :legacy
              post path, params: visit_fields.merge(legacy_view), headers: headers
            when :raw
              post path, params: [legacy_view].to_json, headers: headers.merge("Content-Type" => "text/plain")
            end
          end

          expect(response).to have_http_status(:ok)
          event = Ahoy::Event.sole
          expect(event.properties).to eq("page" => "/de/scores/23.html/")
          expect(event.time).to eq(Time.zone.parse(legacy_view[:time]))
          expect(event.visit.referring_domain).to eq("google.de")
          expect(event.visit.attributes.to_json).not_to include(marker)
          expect(event.visit.country).to be_nil
          expect(log).not_to include(marker)
        end
      end

      it "accepts the page CSRF token as a header or Beacon field, but not a tokenless request" do
        previous = ActionController::Base.allow_forgery_protection
        ActionController::Base.allow_forgery_protection = true
        get "/de/scores", params: { q: marker }, headers: headers
        page = Nokogiri::HTML(response.body)
        expect(page.at_css("body[data-public-page]")).to be_present
        token = page.at_css('meta[name="csrf-token"]')["content"]
        post path, params: { events: [legacy_view] }, headers: headers.merge("X-CSRF-Token" => token), as: :json
        expect(response).to have_http_status(:ok)
        post_beacon(path, events_json: [legacy_view].to_json, authenticity_token: token)
        expect(response).to have_http_status(:ok)
        log = capture_log do
          post path, params: { events: [legacy_view] }, headers: headers, as: :json
          expect(response).to have_http_status(:unprocessable_content)
          post path, params: { events: [legacy_view] }, headers: headers.merge("X-CSRF-Token" => token, "Origin" => "https://#{marker}.test"), as: :json
          expect(response).to have_http_status(:unprocessable_content)
        end
        expect(log).not_to include(marker)
        expect(Ahoy::Event.count).to eq(2)
      ensure
        ActionController::Base.allow_forgery_protection = previous
      end

      it "does not expose the visits API, write a visit or log its fields" do
        log = capture_log do
          post "#{prefix}/visits?probe=#{marker}", params: visit_fields, headers: headers, as: :json
          expect(response).to have_http_status(:not_found)
          post_beacon("#{prefix}/visits", visit_fields)
          expect(response).to have_http_status(:not_found)
          post "#{prefix}/visits.#{marker}", params: visit_fields, headers: headers, as: :json
          expect(response).to have_http_status(:not_found)
        end
        expect(Ahoy::Visit.count).to be_zero
        expect(log).not_to include(marker)
      end

      it "ignores supplied tokens before looking up an existing visit" do
        track_view("page" => "/", "referring_domain" => "source.test")
        visit = Ahoy::Visit.sole
        headers.merge!("Ahoy-Visit" => visit.visit_token, "Ahoy-Visitor" => visit.visitor_token, "REMOTE_ADDR" => "192.0.2.1")
        post path, params: { events: [legacy_view], visit_token: visit.visit_token, visitor_token: visit.visitor_token }, headers: headers, as: :json
        expect(Ahoy::Visit.count).to eq(2)
        expect(visit.events.count).to eq(1)
        expect(Ahoy::Visit.last.visitor_token).not_to eq(visit.visitor_token)
      end

      it "rejects malformed form and query parameters without logging exception text from the request" do
        log = capture_log do
          post path, params: "name=#{marker}%FF", headers: headers.merge("Content-Type" => "application/x-www-form-urlencoded")
          expect(response).to have_http_status(:bad_request)
          post "#{prefix}/events?#{marker}=x&#{marker}[a]=y", params: { events: [legacy_view] }, headers: headers, as: :json
          expect(response).to have_http_status(:bad_request)
        end
        expect(log).not_to include(marker)
        expect(Ahoy::Visit.count).to be_zero
      end

      it "rejects malformed envelopes and invalid events without phantom visits or logged payloads" do
        log = capture_log do
          post path, params: %({"events": ["#{marker}"), headers: headers.merge("Content-Type" => "application/json")
          expect(response).to have_http_status(:bad_request)
          post path, params: { events_json: { private: marker } }, headers: headers, as: :json
          expect(response).to have_http_status(:bad_request)
          # Routing collapses repeated slashes after the request logger runs.
          post "#{prefix}//events//?probe=#{marker}", params: { name: marker, id: marker, properties: { page: "/" } }, headers: headers
          post_beacon(path, events_json: [{ name: "$view", properties: marker }].to_json)
          post path, params: { events: [{ name: "Stretta click", properties: { score_id: marker } }] }, headers: headers, as: :json
        end
        expect(Ahoy::Event.count).to be_zero
        expect(Ahoy::Visit.count).to be_zero
        expect(log).not_to include(marker)
      end
    end
  end

  context "with saved scores" do
    let(:add) { { name: "Saved scores", properties: { action: "add", score_id: free_score.id } } }
    let(:other_actions) { %w[open follow remove].map { |action| { name: "Saved scores", properties: { action: action } } } }

    def send_events(*events)
      post "/_internal/events", params: { events: events }, headers: headers, as: :json
    end

    it "counts actions without a visit, setting analytics cookies or backfilling the first save" do
      send_events(add, *other_actions)
      expect(response).to have_http_status(:ok)
      expect(response.cookies.keys - [Rails.application.config.session_options[:key]]).to be_empty
      expect(Ahoy::Visit.count).to eq(0)
      expect(Ahoy::Event.count).to eq(0)
      expect(SavedScoreAdd.sole.attributes).to eq("date" => Date.current, "score_id" => free_score.id, "total" => 1)
      expect(SavedListAction.pluck(:action, :total).to_h).to eq("open" => 1, "follow" => 1, "remove" => 1)
      track_view("page" => "/")
      send_events(*other_actions)
      expect(SavedScoreVisit.count).to eq(0)
      expect(SavedListAction.sum(:total)).to eq(6)
    end

    it "counts repeated saves separately from a single, ID-free visit marker and never extends the visit" do
      freeze_time
      track_view("page" => "/")
      visit = Ahoy::Visit.sole
      attributes = visit.attributes
      travel Ahoy.visit_duration - 1.minute
      send_events(add, *other_actions, add)
      travel 2.minutes
      send_events(add)
      expect(visit.reload.attributes).to eq(attributes)
      expect(Ahoy::Visit.count).to eq(1)
      expect(Ahoy::Event.sole.name).to eq("$view")
      expect(SavedScoreVisit.sole.attributes).to eq("visit_id" => visit.id, "date" => 2.minutes.ago.utc.to_date)
      expect(SavedScoreAdd.sum(:total)).to eq(3)
    end

    it "uses the API clock across midnight without changing entry, source, views or conversions in a mixed batch" do
      midnight = Time.utc(2026, 12, 12)
      travel_to(midnight + 2)
      early = add.merge(time: midnight.to_f - 1)
      view = { name: "$view", time: midnight.to_f, properties: { page: "/", referring_domain: "search.test" } }
      click = { name: "SMD click", time: midnight.to_f + 1, properties: { score_id: smd.id } }
      post_beacon("/ahoy/events", events_json: [early, click, add, early, view, add.merge(time: 61.seconds.ago.iso8601)].to_json)
      visit = Ahoy::Visit.sole
      expect(visit).to have_attributes(started_at: midnight, referring_domain: "search.test")
      expect(visit.events.order(:time).pluck(:name, :time)).to eq([["$view", midnight], ["SMD click", midnight + 1]])
      expect(SavedScoreVisit.sole.date).to eq(Date.yesterday)
      expect(SavedScoreAdd.pluck(:date, :total).to_h).to eq(Date.yesterday => 2, Date.current => 2)
      [Date.yesterday, Date.current].each { |date| DailyStat.aggregate_for!(date) }
      expect(DailyStat.sole).to have_attributes(date: Date.current, visits: 1, human_visits: 1)
      expect(DailyStat.sole.total_clicks("smd")).to eq(1)
      expect(AffiliateBreakdown.new(today: Date.tomorrow).entries.fetch("Other pages").converting).to eq(1)
    end

    it "rejects non-integer, unsafe, missing and inactive targets, unknown actions and additional properties" do
      deleted = create(:score, deleted_at: Time.current)
      ids = [nil, false, 0, -1, 2**53, free_score.id.to_f, free_score.id.to_s, [free_score.id], {}, deleted.id, Score.maximum(:id) + 1]
      invalid = ids.map { |id| { action: "add", score_id: id } }
      invalid += [{ action: "add" }, { action: "import" }, { action: "undo" }, add[:properties].merge(title: marker)]
      invalid += other_actions.map { |event| event[:properties].merge(score_id: free_score.id) }
      invalid.each_slice(Ahoy.max_events_per_request) do |batch|
        send_events(*batch.map { |properties| add.merge(properties: properties) })
        expect(response).to have_http_status(:ok)
      end
      expect([SavedScoreAdd, SavedListAction, SavedScoreVisit, Ahoy::Visit, Ahoy::Event].map(&:count)).to all(eq(0))
    end

    it "retains bot, prefetch, CSRF and supplied-token protections on saves" do
      previous = ActionController::Base.allow_forgery_protection
      track_view("page" => "/")
      visit = Ahoy::Visit.sole
      browser = headers["HTTP_USER_AGENT"]
      headers["HTTP_USER_AGENT"] = "Googlebot/2.1 (+https://example.test)"
      send_events(add)
      headers["HTTP_USER_AGENT"] = browser
      headers["Sec-Purpose"] = "prefetch;prerender"
      send_events(add)
      headers.delete("Sec-Purpose")
      headers.merge!("REMOTE_ADDR" => "192.0.2.1", "Ahoy-Visit" => visit.visit_token, "Ahoy-Visitor" => visit.visitor_token)
      post "/ahoy/events", params: { events: [add], visit_token: visit.visit_token, visitor_token: visit.visitor_token }, headers: headers, as: :json
      ActionController::Base.allow_forgery_protection = true
      send_events(add)
      expect(response).to have_http_status(:unprocessable_content)
      expect(SavedScoreAdd.sole.total).to eq(1)
      expect(SavedScoreVisit.count).to eq(0)
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end

    it "keeps IDs and rejected payloads out of request logs, SDK breadcrumbs and SQL trace text" do
      score = create(:score, id: 2**53 - 1)
      event = { name: "Saved scores", properties: { action: "add", score_id: score.id } }
      rejected = event.merge(properties: event[:properties].merge(extra: marker))
      crumbs = []
      allow(Sentry).to receive(:add_breadcrumb) { |crumb| crumbs << crumb.data }
      log = capture_log do
        send_events(event, rejected)
        post_beacon("/ahoy/events", events_json: [event, rejected].to_json)
      end
      config = Sentry.configuration
      captured = Sentry::RequestInterface.new(env: request.env, data_collection: config.data_collection, rack_env_whitelist: config.rack_env_whitelist)
      sql = crumbs.filter_map { |data| data[:sql] }
      expect(sql).to include(a_string_matching(/INSERT INTO saved_score_adds .+ VALUES \(\?, \?, 1\)/))
      expect([log, crumbs, captured.to_h].to_json).not_to match(/#{score.id}|#{marker}/)
      expect(SavedScoreAdd.sole.total).to eq(2)
      expect(capture_log { SavedScoreAdd.increment_for(Date.current, score.id) }).not_to include(score.id.to_s)
    end
  end

  it "loads analytics independently from the UI without loading the legacy cookie client" do
    get "/"
    page = Nokogiri::HTML(response.body)
    imports = JSON.parse(page.at_css('script[type="importmap"]').text).fetch("imports")
    expect(imports).not_to have_key("ahoy")
    expect(page.css('script[type="module"]').map(&:text)).to include('import "application"', 'import "analytics"')
  end

  it "filters free text in Rails' request line and parameter log without hiding unrelated keys" do
    log = capture_log { get "/scores", params: { q: marker, draft: marker, refinement: marker, comment: marker, sort: "newest" } }
    expect(log).to include('Started GET "/scores"', "Parameters:", "newest")
    expect(log).not_to include(marker)
    expect(capture_log { get "/about?sort=newest" }).to include('Started GET "/about?sort=newest"')
  end

  it "keeps encoded keys and semicolon tails out of the search request line" do
    ["/scores?%71=#{marker}", "/de?q=one;#{marker}", "/de/smart-search?%64raft=#{marker}"].each do |path|
      log = capture_log { get path }
      expect(response).to have_http_status(:ok)
      expect(log).to include("Started GET", "[FILTERED]")
      expect(log).not_to include(marker)
    end
  end

  it "redacts the incoming Referer in the error SDK without removing it from the request" do
    referer = "http://www.example.com/scores?q=#{marker}"
    env = Rack::MockRequest.env_for("/go/smd/1", "HTTP_REFERER" => referer, "HTTP_CF_CONNECTING_IP" => marker,
                                   "HTTP_AHOY_VISIT" => marker, "HTTP_AHOY_VISITOR" => marker)
    config = Sentry.configuration
    captured = Sentry::RequestInterface.new(env: env, data_collection: config.data_collection, rack_env_whitelist: config.rack_env_whitelist)
    expect(captured.to_h.to_json).not_to include(marker)
    expect(env["HTTP_REFERER"]).to eq(referer)
  end

  it "rejects missing, non-partner and wrong-partner targets without creating a visit" do
    events = [
      { name: "Stretta click", properties: { score_id: smd.id, page_score_id: stretta.id } },
      { name: "SMD click", properties: { score_id: stretta.id } },
      { name: "SMD click", properties: { score_id: free_score.id } },
      { name: "Stretta click", properties: { score_id: Score.maximum(:id) + 1 } }
    ]
    post "/_internal/events", params: { events: events }, headers: headers, as: :json
    expect(Ahoy::Event.count).to be_zero
    expect(Ahoy::Visit.count).to be_zero
  end

  it "keeps both legitimate clicks from a free page and only the internal format direction in a mixed batch" do
    click = { name: "Stretta click", properties: { score_id: stretta.id, page_score_id: free_score.id.to_s, placement: "edition_hero", extra: marker } }
    events = [
      { name: marker, properties: {} }, { name: "$view", properties: ["/"] },
      click, click, { name: "SMD click", properties: { score_id: smd.id.to_s, page_score_id: "7x", placement: marker } },
      { name: "Stretta format switch", properties: { direction: "print_to_download", score_id: 7 } },
      { name: "Stretta format switch", properties: { direction: "download_to_print", placement: "mobile" } },
      { name: "Stretta format switch", properties: { direction: marker } }
    ]
    post "/_internal/events", params: { events: events }, headers: headers, as: :json
    stored_click = ["Stretta click", { "score_id" => stretta.id, "page_score_id" => free_score.id, "placement" => "edition_hero" }]
    expect(Ahoy::Visit.sole.events.order(:id).pluck(:name, :properties)).to eq([
      stored_click, stored_click, ["SMD click", { "score_id" => smd.id }],
      ["Stretta format switch", { "direction" => "print_to_download" }],
      ["Stretta format switch", { "direction" => "download_to_print" }]
    ])
  end

  it "accepts the four placement keys and a target-only legacy click, preserving seconds since epoch" do
    time = 15.seconds.ago.change(usec: 125_000)
    placements = %w[mobile sidebar edition_hero edition_list]
    events = (placements + [nil]).map do |placement|
      { name: "SMD click", time: time.to_f, properties: { score_id: smd.id, placement: placement }.compact }
    end
    post "/_internal/events", params: { events: events }, headers: headers, as: :json
    expect(Ahoy::Event.order(:id).pluck(:properties)).to eq(events.map { |e| e[:properties].stringify_keys })
    expect(Ahoy::Event.pluck(:time).uniq).to eq([time])
  end

  it "rejects invalid targets instead of coercing numeric prefixes or unsafe JavaScript integers" do
    ids = [nil, 0, -1, 1.5, true, "#{smd.id}x", " #{smd.id}", "#{smd.id}e2", [], {}, 2**53, (2**53).to_s]
    ids.each_slice(Ahoy.max_events_per_request) do |batch|
      events = batch.map { |id| { name: "SMD click", properties: { score_id: id } } }
      post "/_internal/events", params: { events: events }, headers: headers, as: :json
    end
    expect(Ahoy::Visit.count).to be_zero
    expect(Ahoy::Event.count).to be_zero
  end

  it "retains public paths in both locales, including search, hubs and HTML variants" do
    pages = %w[/ /de /de/ /de.html /scores /de/scores/ /smart-search /de/pro /about /impressum /scores/23.html
               /composers /de/artists/a-band /genres/sonata/piano /periods/modern /instruments/double-bass
               /ensembles/choir /de/english-horn/beginner /christmas /christmas/choir /de/christmas/flute]
    pages.each { |page| track_view("page" => page) }
    expect(Ahoy::Event.order(:id).pluck(:properties)).to eq(pages.map { |page| { "page" => page } })
  end

  it "rejects non-public paths, free URLs, encoded separators and ambiguous score IDs" do
    pages = [nil, true, [], {}, "https://example.test/", "//host", "/scores?q=x", "/de#x", "/de/admin", "/jobs", "/go/smd/1",
             "/saved", "/de/saved", "/saved/editions", "/scores/1/file/pdf", "/scores/1suffix", "/scores/0", "/scores/9007199254740992", "/de/scores/a", "/up",
             "/smart-search/refine", "/free/text", "/instruments/private", "/genres/private", "/ensembles/private",
             "/artists/a%2fb", "/artists/../b", "/artists/#{'a' * 300}"]
    pages.each { |page| track_view("page" => page) }
    expect(Ahoy::Event.count).to be_zero
    expect(Ahoy::Visit.count).to be_zero
  end

  it "does not let invalid or absent hosts fall back to a supplied URL, even for first-click visits" do
    ["127.0.0.1", "[::1]", "host:8080", "bad..test", "x@site.test", "#{'z' * 64}.test", ["site.test"], nil].each_with_index do |host, i|
      headers["REMOTE_ADDR"] = "192.0.#{i}.1"
      post "/_internal/events", params: { events: [{ name: "$view", properties: { page: "/", referring_domain: host } }],
                                        referrer: "https://other.test/" }, headers: headers, as: :json
      expect(Ahoy::Visit.last.referring_domain).to be_nil
    end
    headers["REMOTE_ADDR"] = "192.0.20.1"
    post "/_internal/events", params: { name: "SMD click", properties: { score_id: smd.id, referring_domain: "site.test" } }, headers: headers
    expect(Ahoy::Visit.last.referring_domain).to be_nil
    expect(Ahoy::Event.count).to eq(9)
  end

  it "excludes the same explicit prefetch signals as score GETs but not unrelated values" do
    %w[Sec-Purpose Purpose X-Moz X-Sec-Purpose].each do |key|
      headers[key] = "prefetch"
      track_view("page" => "/")
      headers.delete(key)
    end
    headers["Sec-Purpose"] = "prefetch;prerender"
    track_view("page" => "/")
    expect(Ahoy::Event.count).to be_zero
    expect(Ahoy::Visit.count).to be_zero
    headers["Sec-Purpose"] = "other"
    expect { track_view("page" => "/") }.to change(Ahoy::Event, :count).by(1)
  end

  it "retains Ahoy's device and bot checks and excludes explicitly identified automation" do
    browser = headers["HTTP_USER_AGENT"]
    products = %w[Playwright/1.53 Selenium/4.0 Puppeteer/1.0 curl/8.9 Wget/1.2 python-requests/2.3 Go-http-client/1.1
                  Claude-User/1.0 Perplexity-User/1.0 meta-externalagent/1.1]
    agents = [nil, "Unknown client without an OS", "Googlebot/2.1 (+https://example.test)"]
    agents.concat(products.map { |product| "#{browser} #{product}" }).each do |ua|
      headers["HTTP_USER_AGENT"] = ua
      track_view("page" => "/")
    end
    expect(Ahoy::Event.count).to be_zero
    expect(Ahoy::Visit.count).to be_zero
  end

  it "does not mistake a CUBOT device, Linux or HeadlessChrome alone for declared automation" do
    browser = headers["HTTP_USER_AGENT"]
    safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1"
    android = browser.sub("X11; Linux x86_64", "Linux; Android 13; CUBOT X30")
    [browser, safari, android, browser.sub("Chrome", "HeadlessChrome"), "#{browser} NotClaude-User/1.0"].each do |ua|
      headers["HTTP_USER_AGENT"] = ua
      expect { track_view("page" => "/") }.to change(Ahoy::Event, :count).by(1)
    end
  end
end
