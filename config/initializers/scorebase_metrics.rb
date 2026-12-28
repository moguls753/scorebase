# frozen_string_literal: true

if (path = ENV["SCOREBASE_STATSD_SOCKET"]).present?
  require_relative "../../lib/scorebase_metrics"
  Rails.application.config.middleware.insert_before 0, ScorebaseMetrics::RequestStart
  ScorebaseMetrics.subscribe(path)
end
