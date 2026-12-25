# frozen_string_literal: true

require "rails_helper"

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
      2.times { expect(packet).to match(/\Ascorebase\.request\.search\.unmarked\.ok:\d+\|ms\z/) }
      expect(@receiver.recv_nonblock(1024, exception: false)).to eq(:wait_readable)
    end

    it "uses Rails' error status, not the exception text, URL, slug or user agent" do
      get composer_path(slug: "private-slug"), headers: { "HTTP_USER_AGENT" => "Mozilla/5.0 (compatible; Googlebot/2.1)" }
      expect(response).to have_http_status(:not_found)
      expect(packet).to match(/\Ascorebase\.request\.hub\.likely_bot\.4xx:\d+\|ms\z/)

      allow(Score).to receive(:catalogue_count).and_raise("private failure")
      expect { get scores_path(q: "private query"), headers: browser }.to raise_error("private failure")
      expect(packet).to match(/\Ascorebase\.request\.search\.unmarked\.5xx:\d+\|ms\z/)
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
