# frozen_string_literal: true

# Standalone SMD vocal scores only. A group key identifies parts, not voicings.
class SmdChoralVoicings
  CATEGORIES = (HubDataBuilder::ENSEMBLE_CATEGORIES.fetch(:choral) - ["Choir"]).freeze
  MAX_LINKS = 3
  GENERIC_TITLES = SmdMatchFinder::GENERIC_FORM_TITLES.union(%w[amen alleluia hallelujah hymn mass motet song untitled]).freeze
  PLACEHOLDERS = (SmdStatusNormalizer::PLACEHOLDER_COMPOSERS + ["Various", "Various Artists"])
    .to_set { |name| MusicText.normalize(name) }.freeze
  # A less specific category can include the named voicing. It doesn't prove a difference.
  BROADER_CATEGORIES = {
    "SSA Choir" => "3-Part Treble Choir", "SAB Choir" => "3-Part Mixed Choir", "TB Choir" => "2-Part Choir"
  }.freeze

  # In running text stick to known codes. Require capitals for compact pairs ("sa" can be a word).
  VOICING_CODES = (SmdStatusNormalizer::VOICING_PATTERNS.map(&:last).grep(/\A[SATB]{2,8}\z/) +
                   %w[SA TB SAA TBB ATB STB SSAB SATBB SATTB AATTBB SSAATTBB]).freeze
  VOICE_SEPARATOR = /[[:space:].,\/\p{Pd}]/
  TITLE_VOICING = Regexp.union(VOICING_CODES.map do |code|
    gap = code.length == 2 ? "#{VOICE_SEPARATOR}{1,3}" : "#{VOICE_SEPARATOR}{0,3}"
    /(?<!\w['’])\b(?:#{code}|(?i:#{code.chars.join(gap)}))\b/
  end)
  PARENTHESIZED_VOICES = /\(\s{0,3}[SATB](?:#{VOICE_SEPARATOR}{0,3}[SATB]){1,7}\.?\s{0,3}\)/i
  UNSUITABLE_TITLE = /\s[-–—]\s|\b(?:unison|mixed|treble|soprano|alto|tenor|baritone|bass|
    (?:\d+[ -]?)?(?:parts?|pt)|score|audio|mp3|cd|tracks?|\w*trax|playback|accompaniment|instrumental|
    full\s+performance|\w*pak|packs?|package|bundle|set)\b/ix

  Scoring = Data.define(:voice_group, :accompaniment, :accompanied, :lyrics_language) do
    def alternative_to?(other)
      voice_group != other.voice_group && compatible?(accompaniment, other.accompaniment) &&
        compatible?(accompanied, other.accompanied) && compatible?(lyrics_language, other.lyrics_language)
    end

    private

    def compatible?(left, right)
      left.nil? || right.nil? || left == right
    end
  end

  class << self
    def for(score)
      return [] unless score.smd? && CATEGORIES.include?(score.smd_category)
      return [] if score.deleted? || score.duplicate_of_id || score.group_key

      current = vocal_scoring(score)
      return [] unless current && identifiable?(score)

      rows = candidates(score)
      # A truncated result cannot prove uniqueness, including on the current side.
      return [] if rows.size > CATEGORIES.size

      # In SQL the artist/brand indexes can displace the selective title lookup.
      editions = rows.select do |row|
        row.artist == score.artist && row.brand == score.brand && row.contributors == score.contributors
      end.group_by(&:smd_category)
      return [] unless editions.delete(score.smd_category) == [score]

      # Extent and scoring are vetoes, never tie-breakers for ambiguous products.
      selected = [current]
      CATEGORIES.filter_map do |category|
        matches = editions[category]
        next unless matches&.one?

        other = matches.first
        next unless other.page_count == score.page_count

        scoring = vocal_scoring(other)
        next unless scoring && selected.all? { |prior| scoring.alternative_to?(prior) }

        selected << scoring
        other
      end.take(MAX_LINKS)
    end

    private

    def candidates(score)
      # Use the folded key for lookup, but require the full, unaltered title.
      Score.active.not_duplicate.where(source: "smd", group_key: nil, smd_category: CATEGORIES)
           .where(score.slice(:title_search_normalized, :title, :composer, :editor, :catalog_number, :key_signature, :time_signature))
           .select(:id, :source, :external_id, :available_for_sale, :price_usd, :page_count, :artist, :brand, :contributors,
                   :smd_category, :main_instrument, :arrangement_category, :voicing, :instruments, :part_names,
                   :has_vocal, :is_instrumental, :has_accompaniment, :lyrics_language)
           .limit(CATEGORIES.size + 1).to_a
    end

    def identifiable?(score)
      title, _, credit = score.title.to_s.partition(" (arr. ")
      return false unless credit.end_with?(")")
      return false if score.title_search_normalized.blank? || title.match?(UNSUITABLE_TITLE) || title_voicing?(title)

      # The crawler stores an ordered list, not roles. Artist is the first name;
      # require the title's explicit arranger to be credited as well.
      names = score.contributors
      return false unless names.is_a?(Array) && names.uniq.size >= 2 && names.first == score.artist
      return false unless names.include?(credit.delete_suffix(")"))
      return false unless meaningful?(score.brand)
      return false unless [score.composer, *names].all? { |name| meaningful?(name) && !ComposerMapping.known_unnormalizable?(name) }

      # Composer normalization may invert a name. Don't assume an uncredited alias.
      return false unless names.include?(score.composer) || names.include?(score.composer.split(", ", 2).reverse.join(" "))

      work = title.partition("(").first
      meaningful?(work) && GENERIC_TITLES.exclude?(MusicText.normalize(work))
    end

    def title_voicing?(title)
      return true if title.match?(TITLE_VOICING)

      # Only a self-contained annotation can safely expand to 2–8 voices in the normalizer's SATB order.
      title.scan(PARENTHESIZED_VOICES).any? do |annotation|
        voices = annotation.upcase.scan(/[SATB]/)
        voices == voices.sort_by { |voice| "SATB".index(voice) }
      end
    end

    def meaningful?(name)
      return false unless name.is_a?(String)

      key = MusicText.normalize(name)
      key.match?(/[a-z]/) && PLACEHOLDERS.exclude?(key)
    end

    def vocal_scoring(score)
      return unless score.recommendable_purchase_target? && score.display_price&.positive? && score.page_count&.positive?
      return unless score.main_instrument == "Choir" && score.arrangement_category == "Choir"
      # The predicate checks has_vocal, not the raw instrumental flag.
      return if score.is_instrumental? || score[:is_instrumental]

      # The normalizer shortens both Mixed and Treble to 3-Part. Never use that
      # hint to choose the category, or silently accept unknown codes like SSAB.
      voicing = score.smd_category.delete_suffix(" Choir").downcase
      allowed = [voicing]
      allowed << "3-part" if voicing.start_with?("3-part ")
      return if score.voicing.present? && !allowed.include?(score.voicing.downcase)

      accompaniments = [score.instruments, score.part_names].compact_blank.filter_map do |list|
        labels = list.downcase.split(/[(),]/).map(&:strip).compact_blank
        instruments, voices = labels.partition { |label| %w[piano organ].include?(label) }
        return if voices.empty?

        voices.each do |label|
          next if %w[choir choral voice].include?(label)
          return unless allowed.include?(label.delete_suffix(" choir").sub(/\A([23]) ?part\b/, '\1-part'))
        end
        instruments.uniq.sort.presence
      end.uniq

      # has_accompaniment? treats even a generic choir label as accompaniment.
      return if accompaniments.many? || (accompaniments.any? && score[:has_accompaniment] == false)

      group = BROADER_CATEGORIES.fetch(score.smd_category, score.smd_category)
      accompanied = accompaniments.any? || score[:has_accompaniment]
      Scoring.new(group, accompaniments.first, accompanied, score.lyrics_language&.strip&.downcase.presence)
    end
  end
end
