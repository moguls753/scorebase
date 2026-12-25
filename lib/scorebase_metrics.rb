# frozen_string_literal: true

require "socket"
require_relative "request_traffic"

class ScorebaseMetrics
  EVENTS = %w[process_action.action_controller perform.active_job].freeze
  QUEUES = %w[default extractions galleries thumbnails pdfs rag].freeze

  def self.subscribe(path)
    subscriber = new(path)
    EVENTS.map { |event| ActiveSupport::Notifications.monotonic_subscribe(event, subscriber) }
  rescue SocketError, SystemCallError, IOError, ArgumentError
    nil
  end

  def initialize(path)
    # Address each datagram by path so exporter restarts need no Rails reconnect.
    @destination = Addrinfo.unix(path, :DGRAM)
    @socket = Socket.new(:UNIX, :DGRAM)
  end

  def call(event, started, finished, _id, payload)
    metric = case event
    when "process_action.action_controller" then request_metric(payload)
    when "perform.active_job" then job_metric(payload)
    end
    return unless metric

    milliseconds = ((finished - started) * 1000).round
    @socket.sendmsg_nonblock("scorebase.#{metric}:#{milliseconds}|ms", 0, @destination, exception: false)
  rescue StandardError
    # Notification errors propagate into Rails. Drop this event without retrying or logging.
    nil
  end

  private

  def request_metric(payload)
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
    traffic = RequestTraffic.metric_label(payload.fetch(:request).env)
    "request.#{page}.#{traffic}.#{status}"
  end

  def job_metric(payload)
    queue = payload.fetch(:job).queue_name
    queue = "other" unless QUEUES.include?(queue)
    outcome = payload[:exception_object] || payload[:aborted] ? "failed" : "returned"
    "job.#{queue}.#{outcome}"
  end
end
