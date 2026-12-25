# frozen_string_literal: true

if (path = ENV["SCOREBASE_STATSD_SOCKET"]).present?
  require_relative "../../lib/scorebase_metrics"
  ScorebaseMetrics.subscribe(path)
end
