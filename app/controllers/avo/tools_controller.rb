class Avo::ToolsController < Avo::ApplicationController
  helper AvoToolsHelper

  COUNTRY_NAMES = {
    "DE" => "Germany", "US" => "United States", "GB" => "United Kingdom",
    "FR" => "France", "ES" => "Spain", "IT" => "Italy", "NL" => "Netherlands",
    "AT" => "Austria", "CH" => "Switzerland", "BE" => "Belgium", "PL" => "Poland",
    "CA" => "Canada", "AU" => "Australia", "BR" => "Brazil", "MX" => "Mexico",
    "JP" => "Japan", "KR" => "South Korea", "CN" => "China", "IN" => "India",
    "RU" => "Russia", "SE" => "Sweden", "NO" => "Norway", "DK" => "Denmark",
    "FI" => "Finland", "PT" => "Portugal", "CZ" => "Czech Republic", "HU" => "Hungary"
  }.freeze

  # Both dashboards default to the same window so their headline numbers stay comparable.
  DEFAULT_WINDOW_DAYS = 30
  MAX_WINDOW_DAYS     = 180

  def analytics
    @page_title = "Analytics Dashboard"
    add_breadcrumb "Analytics"

    days = params[:days]
    days = days.is_a?(String) && days.match?(/\A\d+\z/) ? days.to_i.clamp(1, MAX_WINDOW_DAYS) : DEFAULT_WINDOW_DAYS
    load_daily_stats(days)
    @today = @stats[@dates.last]

    @countries = aggregate_json_field(:countries)
    @referrers = aggregate_json_field(:referrers)
    @paths     = aggregate_json_field(:paths)
    @devices   = aggregate_json_field(:devices)

    score_ids = @paths.first(20).filter_map { |path, _| helpers.extract_score_id(path) }
    @score_titles = Score.where(id: score_ids).pluck(:id, :title).to_h
  end

  def affiliate_stats
    @page_title = "Affiliate Stats"
    add_breadcrumb "Affiliate Stats"

    load_daily_stats(DEFAULT_WINDOW_DAYS)
    @breakdown = AffiliateBreakdown.new(today: @dates.last)
    @top_clicked_scores = top_clicked_scores
  end

  def saved_score_stats
    @page_title = "Saved Scores"
    add_breadcrumb "Saved Scores"
    @stats = SavedScoreStats.new
  end

  def rag_pipeline
    @page_title = "Smart Search"
    add_breadcrumb "Smart Search"

    @rag_health = RagSearch.health
    @retrieval = @rag_health&.dig("retrieval") || {}
  end

  private

  def load_daily_stats(days)
    @range_days = days
    @as_of = Time.current.utc
    @dates = DailyStat.window_dates(days, today: @as_of.to_date)
    @stats = DailyStat.where(date: @dates).index_by(&:date)
    @summary = DailyStat.summary(@stats.values)
    @last_change = @stats.values.map(&:updated_at).max
  end

  def aggregate_json_field(field)
    @stats.each_value.with_object(Hash.new(0)) do |stat, totals|
      next if stat.human_visits.nil?

      stat[field]&.each { |key, count| totals[key] += count }
    end.sort_by { |_, v| -v }.to_h
  end

  def top_clicked_scores
    counts = Hash.new(0)
    @stats.each_value do |stat|
      Score::COMMERCIAL_SOURCES.each do |source|
        day = stat.partner_day(source)
        next unless day

        day.clicks_by_score.each do |id, clicks|
          next if id == DailyStat::UNKNOWN_TARGET || clicks.zero?

          counts[[source, id]] += clicks
        end
      end
    end

    # Match the event partner before ranking; a changed or deleted target
    # still counts toward events but must not take a place or link elsewhere.
    scores = Score.active.where(id: counts.keys.map(&:last)).select(:id, :source, :title, :composer)
      .index_by { |score| score.id.to_s }
    counts.filter_map do |(source, id), clicks|
      score = scores[id]
      [score, Score::COMMERCIAL_PARTNERS.fetch(source), clicks] if score&.source == source
    end.sort_by { |score, _, clicks| [-clicks, score.id] }.first(20)
  end
end
