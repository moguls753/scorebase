class SavedScoreStats
  DAYS = 28
  MIN_COUNT = 5

  attr_reader :dates, :visit_groups, :actions, :sources, :top_scores

  def initialize(today: Time.current.utc.to_date)
    @dates = (today - DAYS)..today.yesterday
    @visit_groups = saving_visits

    adds = SavedScoreAdd.where(date: dates)
    @actions = SavedListAction.where(date: dates).group(:action).sum(:total)
    @actions["add"] = adds.sum(:total)
    @actions.select! { |_, count| count >= MIN_COUNT }

    # Keep the small set of saved IDs outside the SQLite join, not the entire active catalogue.
    totals = adds.group(:score_id).select(:score_id, "SUM(total) AS saves")
    catalogue = Score.active.from(totals, :counts).joins("CROSS JOIN scores ON scores.id = counts.score_id")
    @sources = catalogue.group(:source).having("SUM(counts.saves) >= ?", MIN_COUNT)
      .order(Arel.sql("SUM(counts.saves) DESC")).sum("counts.saves")
    @top_scores = catalogue.where("counts.saves >= ?", MIN_COUNT)
      .select(:id, :title, :catalog_number, :composer, :source, :main_instrument, :instruments, :smd_category,
              *Score::COMMERCIAL_PARTNERS.values.map(&:price_column), "counts.saves")
      .order(Arel.sql("counts.saves DESC, scores.id")).limit(20).to_a
  end

  private

  def saving_visits
    visits = DailyStat.excluding_internal(SavedScoreVisit.joins(:visit).where(date: dates))
    countries = visits.where.not(ahoy_visits: { country: [nil, "", "XX", "T1"] })
    {
      "Device" => groups(visits, "COALESCE(NULLIF(device_type, ''), 'unknown')"),
      "Referrer" => groups(visits, "CASE WHEN NULLIF(referring_domain, '') IS NULL THEN 'Direct / unknown' ELSE 'External' END"),
      "Country" => groups(countries, :country)
    }
  end

  def groups(visits, dimension)
    visits.group(dimension).having("COUNT(*) >= ?", MIN_COUNT).order(Arel.sql("COUNT(*) DESC")).limit(20).count
  end
end
