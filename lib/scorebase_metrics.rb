# frozen_string_literal: true

require "socket"
require "time"
require_relative "request_traffic"

class ScorebaseMetrics
  EVENTS = %w[process_action.action_controller perform.active_job].freeze
  QUEUES = %w[default extractions galleries thumbnails pdfs rag].freeze
  HUB_ACTIONS = %w[
    composers_index artists_index genres_index instruments_index periods_index ensembles_index
    composer artist genre instrument period ensemble
    composer_instrument genre_instrument period_instrument instrument_difficulty
    christmas christmas_choir christmas_instrument
  ].freeze

  # Capture arrival before the Rails middleware stack, not after the controller runs.
  class RequestStart
    def initialize(app)
      @app = app
    end

    def call(env)
      capture_wait(env)
      @app.call(env)
    end

    private

    def capture_wait(env)
      # Both proxies preserve caller-supplied timestamps. Treat this as a hint only.
      header = env["HTTP_X_REQUEST_START"]
      return unless header&.bytesize == 15 && /\At=[0-9]{13}\z/n.match?(header.b)

      wait = Process.clock_gettime(Process::CLOCK_REALTIME, :millisecond) - header.byteslice(2, 13).to_i
      env["scorebase.queue_ms"] = wait if wait.between?(0, 120_000)
    rescue StandardError
      nil
    end
  end

  def self.subscribe(path)
    subscriber = new(path)
    EVENTS.map { |event| ActiveSupport::Notifications.monotonic_subscribe(event, subscriber) }
  rescue SocketError, SystemCallError, IOError, ArgumentError
    nil
  end

  # Sample the master's worker reports, never the request threads themselves.
  def self.start_puma(path)
    publisher = new(path)
    Thread.new do
      loop do
        publisher.sample_puma
        sleep 5
      end
    end
  rescue StandardError
    nil
  end

  def initialize(path)
    # Address each datagram by path so exporter restarts need no Rails reconnect.
    @destination = Addrinfo.unix(path, :DGRAM)
    @socket = Socket.new(:UNIX, :DGRAM)
  end

  def call(event, started, finished, _id, payload)
    milliseconds = ((finished - started) * 1000).round
    packet = case event
    when "process_action.action_controller" then request_packet(payload, milliseconds)
    when "perform.active_job" then "scorebase.#{job_metric(payload)}:#{milliseconds}|ms"
    end
    send_packet(packet) if packet
  rescue StandardError
    # Notification errors propagate into Rails. Drop this event without retrying or logging.
    nil
  end

  def sample_puma
    stats = Puma.stats_hash
    workers = stats.fetch(:worker_status)
    return if workers.empty? || workers.size != stats[:booted_workers]

    cutoff = Time.now - 15
    return if workers.any? { |worker| Time.iso8601(worker.fetch(:last_checkin)) < cutoff }

    pools = workers.map { |worker| worker.fetch(:last_status) }
    capacity = pools.sum { |pool| pool.fetch(:max_threads) }
    # Puma 7 busy_threads includes queued work. Count only occupied slots.
    busy = capacity - pools.sum { |pool| pool.fetch(:pool_capacity) }
    backlog = pools.sum { |pool| pool.fetch(:backlog) }
    send_packet("scorebase.puma.busy_threads:#{busy}|g\n" \
                "scorebase.puma.max_threads:#{capacity}|g\n" \
                "scorebase.puma.backlog:#{backlog}|g")
  rescue StandardError
    # Worker reports may be incomplete while Puma replaces a worker.
    nil
  end

  private

  def send_packet(packet)
    @socket.sendmsg_nonblock(packet, 0, @destination, exception: false)
  end

  def request_packet(payload, milliseconds)
    page = case payload[:controller]
    when "Rails::HealthController" then return
    when "HubPagesController" then "hub"
    when "SmartSearchController" then "smart_search"
    when "ScoresController"
      if payload[:action] == "show"
        "detail"
      else
        payload[:catalogue_search] ? "search" : "other"
      end
    else "other"
    end
    status = case payload[:status]
    when 100..399 then "ok"
    when 400..499 then "4xx"
    when 500..599 then "5xx"
    else return
    end
    env = payload.fetch(:request).env
    traffic = RequestTraffic.metric_label(env)
    packet = "scorebase.request.#{page}.#{traffic}.#{status}:#{milliseconds}|ms"
    if (wait = env["scorebase.queue_ms"])
      packet << "\nscorebase.queue.#{traffic}:#{wait}|ms"
    end
    if milliseconds > 1000 && (page == "hub" || page == "search")
      # Rails redacts even blank q values in payload[:params].
      params = payload[:request].parameters
      kind = page == "hub" ? hub_action(payload[:action]) : search_kind(params)
      number = params[:page]
      pagination = number.respond_to?(:to_i) && number.to_i > 1 ? "later" : "first"
      packet << "\nscorebase.slow_request.#{page}.#{kind}.#{pagination}:1|c"
    end
    packet
  end

  def hub_action(action)
    HUB_ACTIONS.include?(action) ? action : "other"
  end

  def search_kind(params)
    return "other" if params[:q].blank?
    return "q_instrument" if params[:instrument].present?
    return "other" if ScoresController::SEARCH_TRIGGER_PARAMS.any? { |key| params[key].present? }

    "q_only"
  end

  def job_metric(payload)
    queue = payload.fetch(:job).queue_name
    queue = "other" unless QUEUES.include?(queue)
    outcome = payload[:exception_object] || payload[:aborted] ? "failed" : "returned"
    "job.#{queue}.#{outcome}"
  end
end
