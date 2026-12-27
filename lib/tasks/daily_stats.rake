namespace :daily_stats do
  desc "Re-aggregate completed UTC days inside the Ahoy retention window"
  task backfill: :environment do
    # Pruning uses a timestamp, so only part of the oldest date may remain.
    maximum = AggregateDailyStatsJob::RETENTION_DAYS - 1
    input = ENV["DAYS"] || maximum.to_s
    unless input.match?(/\A[1-9]\d*\z/) && input.to_i <= maximum
      raise ArgumentError, "DAYS must be an integer from 1 to #{maximum}"
    end

    today = Date.current
    days = input.to_i
    dates = (today - days)..today.yesterday
    aggregated = dates.count { |date| DailyStat.aggregate_for!(date) }
    puts "Backfill #{dates.begin} to #{dates.end} UTC: #{aggregated} re-aggregated, #{days - aggregated} skipped (no data)."
  end
end
