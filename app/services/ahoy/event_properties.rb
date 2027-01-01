# frozen_string_literal: true

class Ahoy::EventProperties
  # Stimulus reads both IDs as JavaScript numbers.
  MAX_SCORE_ID = (2**53) - 1
  SAVED_SCORES = "Saved scores"
  SLUG = /[a-z0-9]+(?:[-_][a-z0-9]+)*/
  INSTRUMENT = Regexp.union(HubDataBuilder::VALID_INSTRUMENTS.map(&:parameterize))
  PUBLIC_PAGE = %r{
    \A/(?:de/)?(?:
      scores(?:/(?<score_id>\d+))? | smart-search | about | impressum | pro |
      artists(?:/#{SLUG})? | instruments(?:/#{INSTRUMENT})? |
      ensembles(?:/#{Regexp.union(HubDataBuilder::ENSEMBLE_CATEGORIES_FLAT.map(&:parameterize))})? |
      composers(?:/#{SLUG}(?:/#{INSTRUMENT})?)? |
      genres(?:/#{Regexp.union(HubDataBuilder::GENRES_BY_SLUG.keys)}(?:/#{INSTRUMENT})?)? |
      periods(?:/#{Regexp.union(HubDataBuilder::PERIOD_ORDER.map(&:parameterize))}(?:/#{INSTRUMENT})?)? |
      #{INSTRUMENT}/#{Regexp.union(HubDataBuilder::VALID_DIFFICULTIES.keys)} |
      christmas(?:/(?:choir|#{Regexp.union(HubDataBuilder::CHRISTMAS_INSTRUMENTS)}))?
    )(?:\.html)?/?\z
  }x

  def self.public_page?(page)
    return false unless page.is_a?(String) && page.bytesize <= 255
    return true if %w[/ /de /de/ /de.html /de.html/].include?(page)

    match = PUBLIC_PAGE.match(page)
    match.present? && (!match[:score_id] || score_id(match[:score_id]).present?)
  end

  def self.for(name, properties)
    return unless properties.is_a?(Hash)

    case name
    when "$view"
      page = properties["page"]
      { page: page, referring_domain: properties["referring_domain"] } if public_page?(page)
    when *Ahoy::Event::CLICK_EVENTS.values
      target = score_id(properties["score_id"])
      return unless target && Score.exists?(id: target, source: Ahoy::Event::CLICK_EVENTS.key(name))

      placement = properties["placement"]
      {
        score_id: target,
        page_score_id: score_id(properties["page_score_id"]),
        placement: (placement if AffiliateBreakdown::PLACEMENTS.key?(placement))
      }.compact
    when SAVED_SCORES
      action = properties["action"]
      if action == "add" && properties.size == 2
        id = properties["score_id"]
        { action: action, score_id: id } if id.is_a?(Integer) && score_id(id) && Score.active.exists?(id: id)
      elsif properties.size == 1 && %w[remove open follow].include?(action)
        { action: action }
      end
    when "Stretta format switch"
      direction = properties["direction"]
      { direction: direction } if %w[print_to_download download_to_print].include?(direction)
    end
  end

  def self.score_id(value)
    value = value.to_i if value.is_a?(String) && value.match?(/\A[1-9]\d{0,15}\z/)
    value if value.is_a?(Integer) && value.between?(1, MAX_SCORE_ID)
  end
  private_class_method :score_id
end
