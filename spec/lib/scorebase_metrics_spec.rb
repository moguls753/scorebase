# frozen_string_literal: true

require "rails_helper"
require "puma"

RSpec.describe ScorebaseMetrics, type: :request do
  let(:browser) { { "HTTP_USER_AGENT" => "Mozilla/5.0 (desktop browser)" } }

  after do
    @subscriptions&.each { |subscription| ActiveSupport::Notifications.unsubscribe(subscription) }
  end

  describe "Rails notifications" do
    around do |example|
      Dir.mktmpdir do |dir|
        @path = File.join(dir, "statsd.sock")
        @subscriptions = described_class.subscribe(@path)
        @receiver = Socket.new(:UNIX, :DGRAM)
        @receiver.bind(Addrinfo.unix(@path, :DGRAM))
        example.run
      ensure
        @receiver&.close
      end
    end

    def packet
      expect(@receiver.wait_readable(1)).to be_truthy
      @receiver.recv_nonblock(1024)
    end

    it "distinguishes real catalogue searches, including filters, from landing and health checks" do
      get rails_health_check_path
      get root_path, headers: browser
      expect(packet).to match(/\Ascorebase\.request\.other\.unmarked\.ok:\d+\|ms\z/)

      get score_path(create(:score)), headers: browser
      expect(packet).to match(/\Ascorebase\.request\.detail\.unmarked\.ok:\d+\|ms\z/)

      get scores_path(q: "private query"), headers: browser
      get root_path(instrument: "piano"), headers: browser
      2.times { expect(packet.lines(chomp: true).first).to match(/\Ascorebase\.request\.search\.unmarked\.ok:\d+\|ms\z/) }
      expect(@receiver.recv_nonblock(1024, exception: false)).to eq(:wait_readable)
    end

    it "adds a bounded hub counter to the same datagram only above one second" do
      env = browser.merge("REQUEST_METHOD" => "GET", "QUERY_STRING" => "page=2&slug=private", "scorebase.queue_ms" => 1500)
      payload = { request: ActionDispatch::Request.new(env), controller: "HubPagesController", action: "period_instrument", status: 404 }
      ActiveSupport::Notifications.publish("process_action.action_controller", 0.0, 1.0, "id", payload)
      expect(packet).to eq("scorebase.request.hub.unmarked.4xx:1000|ms\nscorebase.queue.unmarked:1500|ms")

      ActiveSupport::Notifications.publish("process_action.action_controller", 0.0, 1.001, "id", payload)
      expect(packet).to eq("scorebase.request.hub.unmarked.4xx:1001|ms\nscorebase.queue.unmarked:1500|ms\n" \
                           "scorebase.slow_request.hub.period_instrument.later:1|c")

      payload[:action] = "private-action"
      ActiveSupport::Notifications.publish("process_action.action_controller", 0.0, 1.001, "id", payload)
      expect(packet).to end_with("\nscorebase.slow_request.hub.other.later:1|c")
      expect(@receiver.recv_nonblock(1024, exception: false)).to eq(:wait_readable)
    end

    it "breaks down only catalogue searches by active query, filters and requested page" do
      payload = { controller: "ScoresController", action: "index", status: 200, catalogue_search: true }
      [
        [{ q: "private", instrument: "piano", genre: "jazz", page: 2 }, "q_instrument.later"],
        [{ q: "private", instrument: " ", sort: "title" }, "q_only.first"],
        [{ q: "private", source: "smd" }, "other.first"],
        [{ q: " ", instrument: "piano", page: [2] }, "other.first"]
      ].each do |params, expected|
        payload[:request] = ActionDispatch::Request.new(browser.merge("REQUEST_METHOD" => "GET", "QUERY_STRING" => params.to_query))
        ActiveSupport::Notifications.publish("process_action.action_controller", 0.0, 1.5, "id", payload)
        expect(packet).to eq("scorebase.request.search.unmarked.ok:1500|ms\nscorebase.slow_request.search.#{expected}:1|c")
      end

      payload.delete(:catalogue_search)
      ActiveSupport::Notifications.publish("process_action.action_controller", 0.0, 1.5, "id", payload)
      expect(packet).to eq("scorebase.request.other.unmarked.ok:1500|ms")
    end

    it "reports the proxy wait at Rack entry in the same datagram as the action" do
      now = 1_800_000_000_000
      allow(Process).to receive(:clock_gettime).and_call_original
      allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :millisecond).and_return(now)
      middleware = described_class::RequestStart.new(lambda do |env|
        payload = { request: ActionDispatch::Request.new(env), controller: "HubPagesController", status: 200 }
        ActiveSupport::Notifications.publish("process_action.action_controller", 1.0, 1.125, "id", payload)
        [200, {}, []]
      end)
      action = "scorebase.request.hub.unmarked.ok:125|ms"
      middleware.call(browser.merge("HTTP_X_REQUEST_START" => "t=#{now - 9500}"))
      expect(packet).to eq("#{action}\nscorebase.queue.unmarked:9500|ms")

      ["t=#{now + 1}", "t=#{now - 120_001}", "t=123456789012x", "t=#{now},t=#{now}"].each do |header|
        middleware.call(browser.merge("HTTP_X_REQUEST_START" => header))
        expect(packet).to eq(action)
      end
    end

    it "aggregates fresh Puma workers without counting the backlog as busy threads" do
      workers = [0, 2].map do |free|
        { last_checkin: Time.now.utc.iso8601, last_status: { max_threads: 3, pool_capacity: free, backlog: free.zero? ? 7 : 0 } }
      end
      allow(Puma).to receive(:stats_hash).and_return(worker_status: workers, booted_workers: 2)
      publisher = described_class.new(@path)
      publisher.sample_puma
      expect(packet.lines(chomp: true)).to contain_exactly(
        "scorebase.puma.busy_threads:4|g", "scorebase.puma.max_threads:6|g", "scorebase.puma.backlog:7|g"
      )

      workers.first[:last_checkin] = 1.minute.ago.iso8601
      publisher.sample_puma
      expect(@receiver.recv_nonblock(1024, exception: false)).to eq(:wait_readable)
    end

    it "uses Rails' error status, not the exception text, URL, slug or user agent" do
      get composer_path(slug: "private-slug"), headers: { "HTTP_USER_AGENT" => "Mozilla/5.0 (compatible; Googlebot/2.1)" }
      expect(response).to have_http_status(:not_found)
      expect(packet.lines(chomp: true).first).to match(/\Ascorebase\.request\.hub\.likely_bot\.4xx:\d+\|ms\z/)

      allow(Score).to receive(:catalogue_count).and_raise("private failure")
      expect { get scores_path(q: "private query"), headers: browser }.to raise_error("private failure")
      expect(packet.lines(chomp: true).first).to match(/\Ascorebase\.request\.search\.unmarked\.5xx:\d+\|ms\z/)
    end

    it "keeps serving requests and resumes sending after the exporter is replaced" do
      @receiver.close
      File.unlink(@path)
      get root_path
      expect(response).to have_http_status(:ok)

      @receiver = Socket.new(:UNIX, :DGRAM)
      @receiver.bind(Addrinfo.unix(@path, :DGRAM))
      get root_path, headers: browser
      expect(packet).to start_with("scorebase.request.other.unmarked.ok:")
    end

    it "gives browser and Turbo prefetch priority over the bot hint" do
      %w[HTTP_SEC_PURPOSE HTTP_X_SEC_PURPOSE HTTP_PURPOSE].each do |header|
        get smart_search_path, headers: { header => "prefetch", "HTTP_USER_AGENT" => "bot" }
        expect(packet).to match(/\Ascorebase\.request\.smart_search\.prefetch\.ok:\d+\|ms\z/)
      end
    end

    it "bounds user agent inspection and sends integer milliseconds even for unknown controllers" do
      agent = "a" * 255 + "é Googlebot"
      payload = { request: ActionDispatch::Request.new("HTTP_USER_AGENT" => agent), controller: "PrivateController", status: 301 }
      ActiveSupport::Notifications.publish("process_action.action_controller", 1.0, 1.125, "private-id", payload)
      expect(packet).to eq("scorebase.request.other.unmarked.ok:125|ms")
    end

    it "times completed and failed Active Job attempts without arbitrary queue names or job details" do
      allow(HubDataBuilder).to receive(:warm_all)
      HubCacheWarmJob.perform_now
      expect(packet).to match(/\Ascorebase\.job\.default\.returned:\d+\|ms\z/)

      allow(HubDataBuilder).to receive(:warm_all).and_raise("private failure")
      job = HubCacheWarmJob.new
      job.queue_name = "private.123"
      expect { job.perform_now }.to raise_error("private failure")
      expect(packet).to match(/\Ascorebase\.job\.other\.failed:\d+\|ms\z/)
    end
  end

  it "tolerates socket setup failure" do
    expect(Socket).to receive(:new).with(:UNIX, :DGRAM).once.and_raise(Errno::EMFILE)
    expect(described_class.subscribe("/metrics/statsd.sock")).to be_nil
  end

  it "makes just one nonblocking attempt per request and never replaces an application error" do
    socket = instance_double(Socket)
    allow(Socket).to receive(:new).and_call_original
    allow(Socket).to receive(:new).with(:UNIX, :DGRAM).and_return(socket)
    @subscriptions = described_class.subscribe("/metrics/statsd.sock")
    destination = have_attributes(unix_path: "/metrics/statsd.sock")
    expect(socket).to receive(:sendmsg_nonblock).with(anything, 0, destination, exception: false).once.ordered.and_return(:wait_writable)
    expect(socket).to receive(:sendmsg_nonblock).with(anything, 0, destination, exception: false).once.ordered.and_raise(Errno::ENOBUFS)

    get root_path
    expect(response).to have_http_status(:ok)
    allow(Score).to receive(:catalogue_count).and_raise("original failure")
    expect { get root_path }.to raise_error("original failure")
  end
end
