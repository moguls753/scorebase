# Attribution from raw events: DailyStat intentionally keeps no visit-level paths.
class AffiliateBreakdown
  PLACEMENTS = {
    "mobile" => "Mobile button", "sidebar" => "Sidebar button",
    "edition_hero" => "Featured edition", "edition_list" => "Edition list"
  }.freeze
  PARTNERS = Ahoy::Event::CLICK_EVENTS.invert.freeze
  Entry = Struct.new(:visits, :converting, :by_partner)

  attr_reader :dates, :entries, :placements

  def initialize(today: Date.current)
    @dates = (today - 28)..today.yesterday
    @entries = Hash.new { |hash, key| hash[key] = Entry.new(0, 0, Hash.new(0)) }
    @placements = Hash.new { |hash, key| hash[key] = Hash.new(0) }
    aggregate
  end

  private

  def aggregate
    pages = {}
    clicks = Hash.new { |hash, id| hash[id] = [] }
    events.each do |visit_id, name, page, placement|
      if name == "$view"
        pages[visit_id] = page unless pages.key?(visit_id)
      else
        clicks[visit_id] << [ PARTNERS.fetch(name), PLACEMENTS.fetch(placement, "Unknown") ]
      end
    end

    scores = entry_scores(pages.values)
    pages.each do |visit_id, page|
      entry = entries[category(page, scores)]
      entry.visits += 1
      next unless clicks.key?(visit_id)

      entry.converting += 1
      clicks[visit_id].map(&:first).uniq.each { |partner| entry.by_partner[partner] += 1 }
      clicks[visit_id].each { |partner, placement| placements[placement][partner] += 1 }
    end
  end

  # Mirror DailyStat's same-day visit/view/click boundary across the entire window.
  def events
    window = dates.begin.beginning_of_day..dates.end.end_of_day
    visits = DailyStat.excluding_internal(Ahoy::Visit.where(started_at: window)).where.not(referring_domain: nil)
    Ahoy::Event.joins(:visit).merge(visits)
      .where(time: window, name: [ "$view", *PARTNERS.keys ])
      .where("date(ahoy_events.time) = date(ahoy_visits.started_at)")
      .order(:time, :id)
      .pluck(:visit_id, :name, Arel.sql(Ahoy::Event::PAGE), Arel.sql("json_extract(ahoy_events.properties, '$.placement')"))
  end

  def score_id(page)
    page.to_s[%r{\A(?:/de)?/scores/(\d+)(?:\.html)?/?\z}, 1]&.to_i
  end

  def entry_scores(pages)
    ids = pages.filter_map { |page| score_id(page) }.uniq
    Score.where(id: ids).pluck(:id, :source, :smd_category).to_h do |id, source, category|
      partner = Score::COMMERCIAL_PARTNERS[source]
      group = case category
      when *HubDataBuilder::ENSEMBLE_CATEGORIES[:choral] then "Choir"
      when *HubDataBuilder::ENSEMBLE_CATEGORIES[:instrumental] then category
      else "Other"
      end
      [ id, partner ? "#{partner.name} · #{group}" : "Free score" ]
    end
  end

  def category(page, scores)
    return "Unknown" if page.blank?
    return "Other pages" unless (id = score_id(page))

    scores.fetch(id, "Unknown")
  end
end
