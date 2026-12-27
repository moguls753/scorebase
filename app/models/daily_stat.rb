# == Schema Information
#
# Table name: daily_stats
#
#  id                        :integer          not null, primary key
#  countries                 :json
#  date                      :date
#  devices                   :json
#  human_converting_visits   :integer
#  human_visits              :integer
#  partner_clicks_by_score   :json
#  partner_converting_visits :json
#  partner_page_visits       :json
#  paths                     :json
#  referrers                 :json
#  smd_clicks_by_score       :json
#  smd_page_visits           :integer
#  visits                    :integer          default(0)
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#
# Indexes
#
#  index_daily_stats_on_date  (date) UNIQUE
#
class DailyStat < ApplicationRecord
  # ENV-configurable so dev/staging/prod can each declare their own on-site hosts.
  INTERNAL_HOSTS = ENV.fetch("INTERNAL_ANALYTICS_HOSTS", "scorebase.org")
                      .split(",").map(&:strip).reject(&:empty?).freeze

  REFERRER_CAPTURE_STARTED_ON = Date.new(2026, 7, 16)

  # Earliest eligible UTC day per funnel. A new click event alone does not establish coverage.
  PARTNER_MEASURED_FROM = {
    "smd" => REFERRER_CAPTURE_STARTED_ON,
    "stretta" => Date.new(2026, 8, 17)
  }.freeze

  # SQLite also extracts JSON booleans as 0/1. Keep them out of the ID groups.
  CLICK_TARGET = <<~SQL.squish.freeze
    CASE WHEN json_type(properties, '$.score_id') IN ('integer', 'text')
         THEN CAST(json_extract(properties, '$.score_id') AS TEXT) END
  SQL
  UNKNOWN_TARGET = "unknown".freeze

  PartnerDay = Data.define(:qualified_visits, :page_visits, :click_visits, :clicks_by_score) do
    def clicks = clicks_by_score.values.sum
  end

  def self.window_dates(days, today: Date.current)
    (today - (days - 1))..today
  end

  scope :in_window, ->(days) { where(date: window_dates(days)) }
  scope :measured,  -> { where.not(human_visits: nil) }

  def self.partner_day_eligible?(source, date)
    start = PARTNER_MEASURED_FROM[source]
    start && date && date >= start
  end

  # Only pre-split rows use the SMD columns. A missing JSON key on a split
  # row is not evidence of zero clicks, even though the old map defaults to {}.
  def partner_day(source)
    return if human_visits.nil? || !DailyStat.partner_day_eligible?(source, date)

    if source == "smd" && partner_page_visits.nil? && partner_converting_visits.nil? && partner_clicks_by_score.nil?
      pages = smd_page_visits
      clicked = human_converting_visits
      targets = smd_clicks_by_score
    else
      pages = partner_page_visits[source] if partner_page_visits.is_a?(Hash)
      clicked = partner_converting_visits[source] if partner_converting_visits.is_a?(Hash)
      targets = partner_clicks_by_score[source] if partner_clicks_by_score.is_a?(Hash)
    end
    return unless targets.is_a?(Hash)
    return unless [pages, clicked, *targets.values].all? { |count| count.is_a?(Integer) && count >= 0 }

    PartnerDay.new(human_visits, pages, clicked, DailyStat.normalize_clicks(targets))
  end

  def total_clicks(source)
    partner_day(source)&.clicks
  end

  # Apply the same SQLite rowid bounds before writing JSON and when reading old maps.
  def self.normalize_clicks(counts)
    counts.each_with_object(Hash.new(0)) do |(key, count), totals|
      id = key.to_s
      id = UNKNOWN_TARGET unless /\A[1-9]\d{0,18}\z/.match?(id) && Integer(id, 10) < 2**63
      totals[id] += count
    end
  end

  # "google." prefix keeps the search TLDs (google.com, google.de, google.co.uk)
  # and drops mail.google.com and the Android app's com.google.* referrers.
  def google_visits
    return if human_visits.nil? || referrers.nil?

    referrers.sum { |host, count| host.start_with?("google.") ? count : 0 }
  end

  def self.summary(rows = measured)
    rows = rows.select(&:human_visits)
    raw = rows.sum(&:visits) if rows.any? && rows.all?(&:visits)
    qualified = rows.sum(&:human_visits) if rows.any?
    google = rows.filter_map(&:google_visits)

    {
      days:          rows.size,
      visits:        raw,
      human_visits:  qualified,
      google_visits: google.empty? ? nil : google.sum,
      referrer_days: google.size,
      avg_human:     qualified&.fdiv(rows.size),
      human_share:   raw&.positive? ? qualified * 100.0 / raw : nil,
      partners:      Score::COMMERCIAL_SOURCES.index_with { |source| partner_summary(rows, source) }
    }
  end

  # Clicks can originate on free pages. Neither set of visits is a subset of
  # the other; both shares use all qualified starts on the same partner days.
  def self.partner_summary(rows, source)
    days = rows.filter_map { |row| row.partner_day(source) }
    base = days.sum(&:qualified_visits)
    pages = days.sum(&:page_visits)
    clicked = days.sum(&:click_visits)

    {
      days:             days.size,
      qualified_visits: days.empty? ? nil : base,
      page_visits:      days.empty? ? nil : pages,
      click_visits:     days.empty? ? nil : clicked,
      clicks:           days.empty? ? nil : days.sum(&:clicks),
      page_share:       base.zero? ? nil : pages * 100.0 / base,
      click_share:      base.zero? ? nil : clicked * 100.0 / base
    }
  end

  def self.excluding_internal(visits)
    return visits if INTERNAL_HOSTS.empty?

    visits.where("referring_domain IS NULL OR referring_domain NOT IN (?)", INTERNAL_HOSTS)
  end

  # Idempotent; skipped on days with no Ahoy data so pre-cutover rows aren't clobbered with zeros.
  def self.aggregate_for!(date)
    uncached do
      # Rails 8.1 starts top-level non-joinable SQLite transactions as DEFERRED.
      # Finish the snapshot before reserving the writer for the one row.
      attrs = transaction(joinable: false) { aggregate_attributes(date) }
      next unless attrs

      transaction do
        row = find_or_initialize_by(date: date)
        # Only replace measured partners. Keep any earlier partial signals intact.
        %i[partner_page_visits partner_converting_visits partner_clicks_by_score].each do |field|
          attrs[field] = row[field].merge(attrs[field]) if attrs.key?(field) && row[field].is_a?(Hash)
        end
        row.update!(attrs)
      end
    end
  end

  def self.aggregate_attributes(date)
    range           = date.beginning_of_day..date.end_of_day
    all_visits      = Ahoy::Visit.where(started_at: range)
    external_visits = excluding_internal(all_visits)
    pageviews = Ahoy::Event.where(time: range, name: "$view")

    now = Time.current.utc
    unless pageviews.exists?
      # A delayed view within Ahoy's one-minute API window can move a start back to yesterday.
      return if date == now.to_date && now.seconds_since_midnight < 1.minute
      return unless all_visits.exists?
    end

    attrs = { visits: external_visits.count }

    if date >= REFERRER_CAPTURE_STARTED_ON
      # Multiple page views are not a substitute for a referrer: crawlers can also browse the catalogue.
      humans      = external_visits.where(id: pageviews.select(:visit_id)).where.not(referring_domain: nil)
      human_views = pageviews.where(visit_id: humans.select(:id))

      events = Ahoy::Event::CLICK_EVENTS.select { |source, _| partner_day_eligible?(source, date) }
      funnel = events.to_h do |source, event_name|
        partner_clicks = Ahoy::Event.where(time: range, name: event_name, visit_id: humans.select(:id))
        [ source, {
          page_visits: human_views.on_partner_score_page(source).distinct.count(:visit_id),
          converting:  partner_clicks.distinct.count(:visit_id),
          by_score:    normalize_clicks(partner_clicks.group(CLICK_TARGET).count)
        } ]
      end

      attrs.merge!(
        human_visits:              humans.count,
        countries:                 humans.where.not(country: nil).group(:country).count,
        referrers:                 humans.group("COALESCE(NULLIF(referring_domain, ''), 'direct')").count,
        devices:                   humans.where.not(device_type: nil).group(:device_type).count,
        paths:                     human_views.group("json_extract(properties, '$.page')").distinct.count(:visit_id),
        partner_page_visits:       funnel.transform_values { |f| f[:page_visits] },
        partner_converting_visits: funnel.transform_values { |f| f[:converting] },
        partner_clicks_by_score:   funnel.transform_values { |f| f[:by_score] },
        # The three SMD columns stay written so the pre-split series keeps one shape.
        smd_page_visits:           funnel.dig("smd", :page_visits),
        human_converting_visits:   funnel.dig("smd", :converting),
        smd_clicks_by_score:       funnel.dig("smd", :by_score)
      )
    end

    attrs
  end
  private_class_method :aggregate_attributes
end
