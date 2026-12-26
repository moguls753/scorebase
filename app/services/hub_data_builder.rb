# frozen_string_literal: true

# Builds and caches hub page data for browse pages.
# Single source of truth for hub data generation logic.
#
# Usage:
#   HubDataBuilder.composers  # Returns cached data, builds if missing
#   HubDataBuilder.warm_all   # Pre-warms all caches (called by HubCacheWarmJob)
#
class HubDataBuilder
  CACHE_TTL = 1.week
  CACHE_FALLBACK_TTL = 1.day
  DETAIL_TTL = 12.hours
  THRESHOLD = 10
  COMPOSERS_KEY = "hub/composers/v2"

  # Leaving the sitemap is reversible, a 404 is not: it deindexes a URL that returns on the next import.
  SERVE_THRESHOLD = 5

  # Historical periods mapped to values the LLM normalizer might output.
  # by_period scope queries the normalized `period` column directly.
  PERIODS = {
    "Medieval" => ["Medieval", "Medieval music"],
    "Renaissance" => ["Renaissance", "Renaissance music", "Late Renaissance"],
    "Baroque" => ["Baroque", "Baroque music"],
    "Classical" => ["Classical", "Classical music"],
    "Romantic" => ["Romantic", "Romantic music", "Late Romantic", "Early Romantic", "19th Century"],
    "Impressionist" => ["Impressionist", "Impressionism", "Impressionistic"],
    "Modern" => [
      "Modern", "Modern music", "Contemporary",
      "20th Century", "21st Century",
      "Early 20th Century", "Early 20th century", "Early 20th century music"
    ]
  }.freeze

  PERIOD_ORDER = %w[Medieval Renaissance Baroque Classical Romantic Impressionist Modern].freeze

  # ===========================================
  # VALID DIFFICULTY LEVELS (for SEO landing pages)
  # ===========================================
  # Maps URL slugs to display names
  VALID_DIFFICULTIES = {
    "beginner" => "Beginner",
    "elementary" => "Elementary",
    "intermediate" => "Intermediate",
    "advanced" => "Advanced",
    "expert" => "Expert"
  }.freeze

  DIFFICULTY_ORDER = %w[beginner elementary intermediate advanced expert].freeze

  # ===========================================
  # CHRISTMAS INSTRUMENTS (seasonal landing pages)
  # ===========================================
  # Subset of instruments with sufficient Christmas content (10+ scores)
  CHRISTMAS_INSTRUMENTS = %w[
    piano organ violin viola cello guitar
    flute clarinet saxophone trumpet horn trombone tuba
  ].freeze

  CHRISTMAS_INSTRUMENT_THRESHOLD = 10

  # ===========================================
  # VALID INSTRUMENTS (allowlist for hub pages)
  # ===========================================
  # Uses LIKE matching, so "guitar" matches "electric guitar", "bass guitar", etc.
  # Keep entries minimal - only add specific variants if they need a separate hub page.
  VALID_INSTRUMENTS = [
    # Keyboard
    "piano", "organ", "harpsichord", "clavichord", "celesta", "harmonium",
    "accordion", "keyboard", "synthesizer",

    # Strings - Bowed
    "violin", "viola", "cello", "double bass", "fiddle",

    # Strings - Plucked
    "guitar", "harp", "lute", "theorbo", "mandolin", "banjo", "ukulele",

    # Woodwinds
    "flute", "piccolo", "recorder",
    "oboe", "english horn",
    "clarinet", "basset horn",
    "bassoon", "contrabassoon",
    "saxophone",

    # Brass
    "trumpet", "cornet", "flugelhorn",
    "horn",
    "trombone",
    "tuba", "euphonium",

    # Percussion
    "timpani", "xylophone", "marimba", "vibraphone", "glockenspiel",
    "percussion", "drums",

    # Voice
    "voice"
  ].freeze

  # The instruments index is trigram FTS, i.e. a plain substring match, so "lute"
  # hits every flute. Stripped before matching; "Baritone Horn" must still count as a horn.
  INSTRUMENT_DECOYS = {
    "lute" => %w[flute],
    "harp" => %w[harpsichord harpsicord],
    "cornet" => %w[cornetto cornett],
    "horn" => ["english horn", "basset horn", "flugelhorn", "hornpipe"],
    "bassoon" => %w[contrabassoon]
  }.freeze

  # ===========================================
  # VALID GENRES (loaded from config/genre_vocabulary.yml)
  # ===========================================
  # Single source of truth for both LLM classification and hub pages.
  GENRE_VOCABULARY_PATH = Rails.root.join("config/genre_vocabulary.yml").freeze
  VALID_GENRES = YAML.load_file(GENRE_VOCABULARY_PATH).fetch("genres").freeze
  GENRES_BY_SLUG = VALID_GENRES.index_by(&:parameterize).freeze

  # ===========================================
  # ENSEMBLE CATEGORIES (SMD smd_category allowlist for buyer-query hub pages)
  # ===========================================
  # smd_category is a MIXED taxonomy — most values are formats ("Piano Solo").
  # NEVER auto-derive: only these curated ensemble values get a hub. Grouped for
  # the index UX. A genuinely new smd_category needs a one-line edit here.
  ENSEMBLE_CATEGORIES = {
    instrumental: [
      "Concert Band", "Jazz Ensemble", "Orchestra", "Marching Band",
      "Full Orchestra", "Concert Band: Flex-Band", "Guitar Ensemble", "Ukulele Ensemble",
      # Brass Ensemble exists as an SMD category (137 rows) but was never in the
      # allowlist; the other two arrive with Stretta. A brass band is not a brass
      # ensemble — 18,147 Stretta rows are the British ~28-player band, 12,588 are
      # quintets and generic brass — so both earn a page.
      "Brass Band", "Brass Ensemble", "Chamber Ensemble"
    ],
    choral: [
      "SATB Choir", "2-Part Choir", "SSA Choir", "SAB Choir", "3-Part Mixed Choir",
      "Choir", "TTBB Choir", "Unison Choir", "3-Part Treble Choir", "TB Choir",
      "SSAA Choir", "TBB Choir"
    ]
  }.freeze

  ENSEMBLE_CATEGORIES_FLAT = ENSEMBLE_CATEGORIES.values.flatten.freeze

  class << self
    # Public accessors - read from cache with fallback to building
    def composers
      fetch_or_build(COMPOSERS_KEY) { build_composers }
    end

    def artists
      fetch_or_build("hub/artists") { build_artists }
    end

    def genres
      fetch_or_build("hub/genres") { build_genres }
    end

    def instruments
      fetch_or_build("hub/instruments") { build_instruments }
    end

    def periods
      fetch_or_build("hub/periods") { build_periods }
    end

    def ensembles
      fetch_or_build("hub/ensembles") { build_ensembles }
    end

    # Grouped structure for the /ensembles landing page. Reuses the flat build
    # result and buckets each item back into its ENSEMBLE_CATEGORIES group,
    # dropping groups/items that fall below THRESHOLD.
    def ensemble_groups
      built = ensembles.index_by { |item| item[:name] }
      ENSEMBLE_CATEGORIES.transform_values do |names|
        names.filter_map { |name| built[name] }
      end
    end

    def cached_count(key, force: false, &block)
      Rails.cache.fetch("hub/count/#{key}", expires_in: DETAIL_TTL, force:, &block)
    end

    def cached_filters(key, force: false, &block)
      Rails.cache.fetch("hub/filters/#{key}", expires_in: DETAIL_TTL, force:, &block)
    end

    # Refresh the expensive unfiltered metadata, never the live card ranking.
    def warm_large_hubs
      instruments.each do |item|
        next if item[:count] < Score::DENSE_HUB_MIN

        name = item[:name]
        warm_detail("instrument/#{item[:slug]}", Score.active.by_instrument(name))
        next unless Score::LARGE_FTS_INSTRUMENTS.include?(name.downcase)

        DIFFICULTY_ORDER.each do |level|
          warm_detail("instrument-difficulty/#{item[:slug]}/#{level}", Score.instrument_difficulty_hub(name, level))
        end
      end
      periods.each do |item|
        next if item[:count] < Score::DENSE_HUB_MIN

        scope = Score.active.by_period(item[:name])
        warm_detail("period/#{item[:slug]}", scope, period: true)
        # Combination pages count visible cards, not the raw catalogue rows.
        instrument_counts(scope.deduplicate_arrangements).each do |instrument, count|
          next if count < SERVE_THRESHOLD

          cached_count("period-instrument/#{item[:slug]}/#{instrument.parameterize}", force: true) { count }
        end
      end
    end

    # Each facet applies the other filters but not its own.
    def instrument_filters(scope, composer_slug: nil, genre: nil)
      composers = scope.by_genre(genre).where.not(composer: [nil, ""])
                       .group(:composer).order(Arel.sql("COUNT(*) DESC")).limit(50).pluck(:composer)
      scope = scope.where(composer: find_by_slug(:composers, composer_slug)) if composer_slug.present?
      genres = scope.where.not(genre: [nil, ""]).distinct.pluck(:genre).map(&:downcase)
      {
        composers: composers.map { |name| { name:, slug: name.parameterize } },
        genres: VALID_GENRES.filter_map do |name|
          { name:, slug: name.parameterize } if genres.any? { |value| value.include?(name.downcase) }
        end
      }
    end

    def period_filters(scope, instrument: nil, composer_slug: nil, genre: nil)
      options = instrument_filters(scope.by_instrument(instrument), composer_slug:, genre:)
      scope = scope.where(composer: find_by_slug(:composers, composer_slug)) if composer_slug.present?
      values = scope.by_genre(genre).where.not(instruments: [nil, ""]).distinct.pluck(:instruments).map(&:downcase)
      options[:instruments] = VALID_INSTRUMENTS.filter_map do |name|
        { name: name.titleize, slug: name.parameterize } if values.any? { |value| value.include?(name) }
      end
      options
    end

    # Aggregate distinct fields, not every card, using the same multi-word and decoy rules as hub links.
    def ensemble_instruments(scope)
      fields = scope.select(:instruments).distinct
      instrument_counts(Score.from(fields, :scores)).filter_map do |name, count|
        { name: name.titleize, slug: name.parameterize } if count.positive?
      end
    end

    # Pre-warm all caches (called by HubCacheWarmJob)
    def warm_all
      Rails.logger.info "[HubDataBuilder] Starting cache warm..."

      %i[composers artists genres instruments periods ensembles].each do |key|
        listed, band = send("build_#{key}", threshold: SERVE_THRESHOLD).partition { |item| item[:count] >= THRESHOLD }
        Rails.cache.write(key == :composers ? COMPOSERS_KEY : "hub/#{key}", listed, expires_in: CACHE_TTL)
        Rails.cache.write("hub/serve/#{key}", band, expires_in: CACHE_TTL)
        Rails.logger.info "[HubDataBuilder] Cached #{listed.size} #{key} (+#{band.size} serve-only)"
      end

      warm_top_instruments
      Rails.logger.info "[HubDataBuilder] Cache warm complete"
    end

    def warm_top_instruments
      started = Time.current
      count = 0
      { composer: composers, genre: genres, period: periods }.each do |type, items|
        items.each do |item|
          Rails.cache.write(top_instruments_key(type, item[:name]),
                            build_top_instruments_for(type, item[:name]), expires_in: CACHE_TTL)
          count += 1
        end
      end
      Rails.logger.info "[HubDataBuilder] Cached #{count} top_instruments in #{(Time.current - started).round}s"
    end

    # Returns top instruments for a given dimension that meet the threshold
    # Used for cross-linking on single-dimension hub pages
    #
    # @param type [Symbol] :period, :genre, or :composer
    # @param name [String] The dimension value (e.g., "Classical", "Sonata", "Bach, Johann Sebastian")
    # @param limit [Integer] Maximum number of instruments to return (default 6)
    # @param minimum_candidates [Integer] Minimum ranked instruments before excluding dead links
    # @return [Array<Hash>] Visible card counts in the original catalogue ranking
    def top_instruments_for(type, name, limit: 6, minimum_candidates: 0)
      cache_key = top_instruments_key(type, name)
      # Cache all matching instruments, slice to limit after retrieval
      # This avoids cache key conflicts when different limits are requested
      all_instruments = fetch_or_build(cache_key) { build_top_instruments_for(type, name) }
      # Keep the existing row threshold, but never let a dead target displace a serving sibling.
      return [] if all_instruments.size < minimum_candidates

      all_instruments.select { |item| item[:count] >= SERVE_THRESHOLD }.first(limit)
    end

    # Returns periods for a given instrument that meet the threshold
    # Used for cross-linking on instrument hub pages
    #
    # @param instrument_name [String] The instrument name (e.g., "Piano", "Violin")
    # @return [Array<Hash>] Array of {name:, slug:, count:} in PERIOD_ORDER
    def periods_for_instrument(instrument_name)
      cache_key = "hub/periods_for_instrument/#{instrument_name.parameterize}"
      fetch_or_build(cache_key) { build_periods_for_instrument(instrument_name) }
    end

    # Slug lookups - verifies item still meets threshold (cache can be stale)
    def find_by_slug(type, slug)
      # Special case for difficulties - no threshold check needed
      if type == :difficulties
        return VALID_DIFFICULTIES[slug]
      end

      item = public_send(type).find { |i| i[:slug] == slug } || serve_band(type).find { |i| i[:slug] == slug }
      return nil unless item

      item[:name] if meets_serve_threshold?(type, item[:name])
    end

    # Hubs between SERVE_THRESHOLD and THRESHOLD: neither listed nor sitemapped, but
    # they render — so a hub dipping under THRESHOLD keeps serving instead of 404ing.
    def serve_band(type)
      fetch_or_build("hub/serve/#{type}") do
        send("build_#{type}", threshold: SERVE_THRESHOLD).select { |item| item[:count] < THRESHOLD }
      end
    end

    # Get count for instrument + difficulty combination
    def instrument_difficulty_count(instrument_name, difficulty_slug)
      Score.instrument_difficulty_hub(instrument_name, difficulty_slug).count
    end

    private

    def warm_detail(key, scope, period: false)
      count = scope.count
      return if count < SERVE_THRESHOLD

      cached_count(key, force: true) { count }
      cached_filters(key, force: true) { period ? period_filters(scope) : instrument_filters(scope) }
    end

    def top_instruments_key(type, name)
      "hub/top_instruments/v2/#{type}/#{name}"
    end

    def build_top_instruments_for(type, name)
      base_scope = case type
      when :period then Score.active.by_period(name)
      when :genre then Score.active.by_genre(name)
      when :composer then Score.active.where(composer: name)
      else return []
      end

      # Raw rows determine listing and rank; the destination counts only visible cards.
      # Test each distinct instrumentation once, even for large composer hubs.
      table = Score.arel_table
      fields = base_scope.group(:instruments).select(:instruments, table[:id].count.as("total"),
        table[:id].count.filter(Score.deduplicate_arrangements.where_clause.ast).as("cards"))
      aggregates = VALID_INSTRUMENTS.flat_map do |name|
        predicate = Score.hub_instrument_predicate(name)
        [table[:total].sum.filter(predicate), table[:cards].sum.filter(predicate)]
      end
      counts = Score.from(fields, :scores).pick(*aggregates)
      VALID_INSTRUMENTS.zip(counts.each_slice(2)).filter_map do |instrument, (total, cards)|
        next if total.to_i < THRESHOLD

        { name: instrument.titleize, slug: instrument.parameterize, count: cards, total: total }
      end.sort_by { |item| -item[:total] }
    end

    # One pass over the hub instead of one query per instrument.
    def instrument_counts(scope)
      aggregates = VALID_INSTRUMENTS.map do |instrument|
        Score.arel_table[:instruments].count.filter(Score.hub_instrument_predicate(instrument))
      end
      counts = scope.pick(*aggregates)
      counts ? VALID_INSTRUMENTS.zip(counts) : []
    end

    def build_periods_for_instrument(instrument_name)
      base_scope = Score.active.by_instrument(instrument_name)

      # Return in PERIOD_ORDER (chronological) rather than by count
      PERIOD_ORDER.filter_map do |period|
        count = base_scope.by_period(period).count
        next if count < THRESHOLD

        { name: period, slug: period.parameterize, count: count }
      end
    end

    def meets_serve_threshold?(type, name)
      scope = case type
      when :composers then Score.active.where(composer: name)
      when :artists then Score.active.where(artist: name)
      when :genres then Score.active.by_genre(name)
      when :instruments then Score.active.by_instrument(name, for_threshold: true)
      when :periods then Score.active.by_period(name)
      when :ensembles then Score.active.where(smd_category: name).deduplicate_arrangements
      else return false
      end

      if type == :instruments || type == :ensembles
        scope.offset(SERVE_THRESHOLD - 1).exists?
      else
        scope.count >= SERVE_THRESHOLD
      end
    end

    def fetch_or_build(key, &block)
      Rails.cache.fetch(key, expires_in: CACHE_FALLBACK_TTL, &block)
    end

    def build_composers(threshold: THRESHOLD)
      valid_composers = ComposerMapping.normalizable.pluck(:normalized_name).uniq
      composer_counts = Score.active.where(composer: valid_composers).group(:composer).order(:composer).count

      # The route uses the first (largest) hub for a slug. Use that same identity for
      # the directory, warmup and sitemap; never pool different composers' scores.
      build_hub_items(composer_counts, threshold: threshold).uniq { |item| item[:slug] }
    end

    def build_artists(threshold: THRESHOLD)
      # Artists are SMD non-classical scores with artist field populated
      artist_counts = Score.active
                           .where.not(artist: [nil, ""])
                           .group(:artist)
                           .count

      build_hub_items(artist_counts, threshold: threshold)
    end

    def build_genres(threshold: THRESHOLD)
      # Count using by_genre scope (exact match + normalized) so counts match actual results
      VALID_GENRES.filter_map do |genre|
        count = Score.active.by_genre(genre).count
        next if count < threshold

        { name: genre, slug: genre.parameterize, count: count }
      end.sort_by { |item| -item[:count] }
    end

    def build_instruments(threshold: THRESHOLD)
      # Count using LIKE matching (same as by_instrument scope) so counts match actual results
      VALID_INSTRUMENTS.filter_map do |instrument|
        count = Score.active.by_instrument(instrument).count
        next if count < threshold

        { name: instrument.titleize, slug: instrument.parameterize, count: count }
      end.sort_by { |item| -item[:count] }
    end

    def build_periods(threshold: THRESHOLD)
      PERIOD_ORDER.filter_map do |period_name|
        count = Score.active.by_period(period_name).count
        next if count < threshold

        { name: period_name, slug: period_name.parameterize, count: count }
      end
    end

    def build_ensembles(threshold: THRESHOLD)
      # Count deduplicated arrangements (reps + ungrouped) so each card is one
      # arrangement, not a part dump. smd_category is exact-match here.
      ENSEMBLE_CATEGORIES_FLAT.filter_map do |cat|
        count = Score.active.where(smd_category: cat).deduplicate_arrangements.count
        next if count < threshold

        { name: cat, slug: cat.parameterize, count: count }
      end.sort_by { |item| -item[:count] }
    end

    # Convert counts hash to sorted hub items array
    def build_hub_items(counts, threshold: THRESHOLD)
      counts
        .select { |_, count| count >= threshold }
        .sort_by { |_, count| -count }
        .map do |name, count|
          if block_given?
            yield(name, count)
          else
            { name: name, slug: name.parameterize, count: count }
          end
        end
        .reject { |item| item[:slug].blank? } # a fully non-Latin name parameterizes to "", which is not a URL
    end
  end
end
