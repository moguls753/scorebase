# == Schema Information
#
# Table name: scores
#
#  id                         :integer          not null, primary key
#  accidental_count           :integer
#  ambitus_semitones          :integer
#  arpeggio_mark_count        :integer
#  arrangement_category       :string
#  artist                     :string
#  available_for_sale         :boolean
#  avg_chord_span             :float
#  beat_count                 :integer
#  brand                      :string
#  cadence_types              :text
#  catalog_number             :string
#  chord_count                :integer
#  chromatic_note_count       :integer
#  chromatic_ratio            :float
#  clefs_used                 :text
#  complexity                 :integer
#  composer                   :string
#  composer_search_normalized :string
#  composer_status            :string           default("pending"), not null
#  computed_difficulty        :integer
#  contrary_motion_ratio      :float
#  contributors               :json
#  cpdl_number                :string
#  data_path                  :string
#  deleted_at                 :datetime
#  description                :text
#  detected_instruments       :text
#  duration_seconds           :float
#  dynamic_range              :string
#  editor                     :string
#  estimated_duration_seconds :float
#  estimated_tempo_bpm        :integer
#  event_count                :integer
#  expression_markings        :text
#  external_url               :string
#  extracted_at               :datetime
#  extracted_lyrics           :text
#  extraction_error           :text
#  extraction_status          :string           default("pending"), not null
#  favorites                  :integer          default(0)
#  final_cadence              :string
#  form_analysis              :string
#  genre                      :text
#  genre_status               :string           default("pending"), not null
#  grace_note_count           :integer
#  grade_source               :string
#  grade_status               :string           default("pending"), not null
#  group_key                  :string
#  group_rank                 :integer
#  harmonic_rhythm            :float
#  has_accompaniment          :boolean
#  has_articulations          :boolean
#  has_dynamics               :boolean
#  has_extracted_lyrics       :boolean
#  has_fermatas               :boolean
#  has_ornaments              :boolean
#  has_ottava                 :boolean
#  has_pedal_marks            :boolean
#  has_tempo_changes          :boolean
#  has_vocal                  :boolean
#  has_vocal_status           :string           default("pending"), not null
#  highest_pitch              :string
#  index_version              :integer
#  indexed_at                 :datetime
#  instrument_families        :text
#  instruments                :string
#  instruments_status         :string           default("pending"), not null
#  interval_count             :integer
#  interval_distribution      :json
#  is_arrangeme               :boolean
#  is_group_representative    :boolean
#  is_instrumental            :boolean
#  is_interactive             :boolean
#  is_multi_movement          :boolean
#  key_confidence             :float
#  key_correlations           :json
#  key_signature              :string
#  language                   :string
#  largest_interval           :integer
#  last_crawled_at            :datetime
#  leap_count                 :integer
#  leaps_per_measure          :float
#  license                    :string
#  lowest_pitch               :string
#  lyrics                     :text
#  lyrics_language            :string
#  main_instrument            :string
#  max_chord_span             :integer
#  measure_count              :integer
#  melodic_complexity         :float
#  melodic_contour            :string
#  metadata_path              :string
#  meter_classification       :string
#  mid_path                   :string
#  modulation_count           :integer
#  modulation_targets         :json
#  modulations                :text
#  mordent_count              :integer
#  music21_version            :string
#  musicxml_source            :string
#  mxl_path                   :string
#  note_density               :float
#  num_parts                  :integer
#  oblique_motion_ratio       :float
#  off_beat_count             :integer
#  original_price_eur         :decimal(8, 2)
#  original_price_usd         :decimal(8, 2)
#  page_count                 :integer
#  parallel_motion_ratio      :float
#  part_names                 :text
#  partner_slug               :string
#  pdf_path                   :string
#  pedagogical_grade          :string
#  pedagogical_grade_de       :string
#  period                     :string
#  period_status              :string           default("pending"), not null
#  pitch_class_distribution   :json
#  pitch_count                :integer
#  pitch_range                :string
#  pitch_range_per_part       :json
#  posted_date                :date
#  predominant_rhythm         :string
#  preview_image_url          :string
#  price_eur                  :decimal(8, 2)
#  price_usd                  :decimal(8, 2)
#  rag_status                 :string           default("pending"), not null
#  rating                     :decimal(3, 2)
#  repeats_count              :integer
#  review_count               :integer
#  rhythm_distribution        :json
#  rhythmic_variety           :float
#  search_text                :text
#  search_text_fingerprint    :string
#  search_text_generated_at   :datetime
#  sections_count             :integer
#  simultaneous_note_avg      :float
#  slur_count                 :integer
#  smd_category               :string
#  source                     :string           default("pdmx")
#  stepwise_count             :integer
#  stepwise_motion_ratio      :float
#  stretta_metadata           :json
#  syllable_count             :integer
#  syncopation_level          :float
#  tags                       :text
#  tempo_bpm                  :integer
#  tempo_marking              :string
#  tempo_referent             :float
#  tessitura                  :json
#  texture_type               :string
#  texture_variation          :float
#  thumbnail_url              :string
#  time_signature             :string
#  title                      :string
#  title_search_normalized    :string
#  total_quarter_length       :float
#  tremolo_count              :integer
#  trill_count                :integer
#  turn_count                 :integer
#  unique_chord_count         :integer
#  unique_duration_count      :integer
#  unique_pitches             :integer
#  vertical_density           :float
#  views                      :integer          default(0)
#  voice_independence         :float
#  voice_ranges               :json
#  voicing                    :string
#  voicing_status             :string           default("pending"), not null
#  work_key                   :string
#  created_at                 :datetime         not null
#  updated_at                 :datetime         not null
#  duplicate_of_id            :integer
#  external_id                :string
#
# Indexes
#
#  index_scores_active_by_created_at             (created_at) WHERE deleted_at IS NULL
#  index_scores_christmas_by_views               (deleted_at,views) WHERE deleted_at IS NULL AND (LOWER(tags) LIKE '%christmas%' OR LOWER(title) LIKE '%christmas%') IS TRUE
#  index_scores_christmas_choir_by_views         (deleted_at,views) WHERE deleted_at IS NULL AND (LOWER(tags) LIKE '%christmas%' OR LOWER(title) LIKE '%christmas%') AND (instruments LIKE '%SATB%' OR voicing LIKE '%SATB%')
#  index_scores_on_ambitus_semitones             (ambitus_semitones)
#  index_scores_on_artist                        (artist)
#  index_scores_on_brand                         (brand)
#  index_scores_on_chromatic_ratio               (chromatic_ratio)
#  index_scores_on_complexity                    (complexity)
#  index_scores_on_composer                      (composer)
#  index_scores_on_composer_search_normalized    (composer_search_normalized)
#  index_scores_on_composer_status               (composer_status)
#  index_scores_on_computed_difficulty           (computed_difficulty)
#  index_scores_on_created_at                    (created_at)
#  index_scores_on_deleted_at                    (deleted_at)
#  index_scores_on_duplicate_of_id               (duplicate_of_id) WHERE duplicate_of_id IS NOT NULL
#  index_scores_on_duration_seconds              (duration_seconds)
#  index_scores_on_event_count                   (event_count)
#  index_scores_on_external_id                   (external_id)
#  index_scores_on_extraction_status             (extraction_status)
#  index_scores_on_genre                         (genre)
#  index_scores_on_genre_status                  (genre_status)
#  index_scores_on_genre_status_and_lower_genre  (genre_status, LOWER(genre))
#  index_scores_on_grade_status                  (grade_status)
#  index_scores_on_group_key_and_representative  (group_key,is_group_representative)
#  index_scores_on_has_extracted_lyrics          (has_extracted_lyrics)
#  index_scores_on_has_vocal                     (has_vocal)
#  index_scores_on_has_vocal_status              (has_vocal_status)
#  index_scores_on_highest_pitch                 (highest_pitch)
#  index_scores_on_indexed_at                    (indexed_at)
#  index_scores_on_instruments                   (instruments)
#  index_scores_on_instruments_status            (instruments_status)
#  index_scores_on_is_arrangeme                  (is_arrangeme)
#  index_scores_on_is_group_representative       (is_group_representative) WHERE is_group_representative = 1
#  index_scores_on_key_confidence                (key_confidence)
#  index_scores_on_key_signature                 (key_signature)
#  index_scores_on_lowest_pitch                  (lowest_pitch)
#  index_scores_on_measure_count                 (measure_count)
#  index_scores_on_melodic_complexity            (melodic_complexity)
#  index_scores_on_modulation_count              (modulation_count)
#  index_scores_on_num_parts                     (num_parts)
#  index_scores_on_pedagogical_grade             (pedagogical_grade)
#  index_scores_on_period                        (period)
#  index_scores_on_period_and_deleted_at         (period,deleted_at)
#  index_scores_on_period_status                 (period_status)
#  index_scores_on_price_usd                     (price_usd)
#  index_scores_on_rag_status                    (rag_status)
#  index_scores_on_rating                        (rating)
#  index_scores_on_smd_category_and_deleted_at   (smd_category,deleted_at)
#  index_scores_on_source                        (source)
#  index_scores_on_source_and_external_id        (source,external_id) UNIQUE
#  index_scores_on_source_and_last_crawled_at    (source,last_crawled_at)
#  index_scores_on_tempo_bpm                     (tempo_bpm)
#  index_scores_on_texture_type                  (texture_type)
#  index_scores_on_time_signature                (time_signature)
#  index_scores_on_title_search_normalized       (title_search_normalized)
#  index_scores_on_views                         (views)
#  index_scores_on_voicing                       (voicing)
#  index_scores_on_voicing_status                (voicing_status)
#  index_scores_on_work_key                      (work_key)
#
class Score < ApplicationRecord
  include Commercial
  include MusicFacts
  include Thumbnailable
  include Galleried
  include PdfSyncable

  # Sources
  SOURCES = %w[pdmx cpdl imslp openscore-lieder openscore-quartets smd stretta].freeze

  # Instrument patterns for grouping SMD ensemble parts
  INSTRUMENT_PATTERNS = [
    /^(Full |Conductor)/i,
    /^Score$/i,
    /^Piano/i,
    /^(Keyboard|Synthesizer|Synth|Organ|Electric Piano|Celesta|Electronic Keyboard)/i,
    /^(Flute|Piccolo)/i,
    /^(Clarinet|Bass Clarinet)/i,
    /^(Oboe|Bassoon|Contrabassoon|English Horn)/i,
    /^(Sax|Saxophone|Bari Sax)/i,
    /^(Trumpet|Cornet|Flugelhorn)/i,
    /^(Trombone)/i,
    /^(Horn|French Horn)/i,
    /^(Tuba|Euphonium|Baritone)/i,
    /^(Violin|Viola|Cello|Bass|Contrabass|String Bass|Double Bass|Upright Bass)/i,
    /^(Harp)/i,
    /^String[ \/](Electric|Reduction)/i,
    /^Strings /i,
    /^(Percussion|Drums|Drum Set|Timpani|Mallet|Aux|Vibes|Vibraphone)/i,
    /^(Glockenspiel|Xylophone|Marimba|Snare|Cymbals|Suspended Cymbal)/i,
    /^(Tom|Bells|Chimes|Congas|Bongos|Maracas|Claves|Tambourine)/i,
    /^(Triangle|Shaker|Cowbell|Wood ?Block|Multiple Bass|Djembe|Timbales|Cabasa|Shekere|Sleigh Bells|Cajon)/i,
    /^(Handbells|Guiro|Pitched Percussion|Un-?pitched Percussion)/i,
    /^Quad /i,
    /^(Guitar|Electric Guitar|Electric Bass|Acoustic Guitar|Capo Guitar|Lead Guitar)/i,
    /^(Voice|Vocal|Soprano|Alto|Tenor|Baritone|Choir|Chorus)/i,
    /^(SATB|SSAB|SSAA|SAB|SSA|TTBB|TB)\b/i,
    /^[23][ -]?(pt|Part)/i,
    /^(Fiddle|Mandolin|Banjo|Ukulele|Dulcimer|Recorder|Harmonica|Accordion|Dobro|Pennywhistle|Bodhran)/i,
    /^(Eb|Bb|F|C) /i,
    /^(1st|2nd|3rd|4th|[0-9]+(st|nd|rd|th)?) /i,
    /^(Orchestral|Convertible|Alternate|Alt\.|Solo|Sub\.)/i,
    /^(Rhythm|Acoustic)/i,
    /^Armonia$/i
  ].freeze

  # Affiliate IDs for commission tracking
  SMD_AFFILIATE_ID = "67428".freeze
  STRETTA_AFFILIATE_ID = "b008e0ce1bb1b3e67cf6aa709dd128a0".freeze

  # Active Storage attachments
  has_one_attached :pdf_file

  # Normalize empty strings to nil (forms often send "" instead of nil)
  normalizes :external_id, with: ->(value) { value.presence }

  # Validations
  validates :title, presence: true
  validates :data_path, uniqueness: true, allow_nil: true
  validates :external_id, uniqueness: { scope: :source }, allow_nil: true
  validates :source, inclusion: { in: SOURCES }, allow_nil: true

  # Keep normalized search columns in sync
  before_save :update_normalized_search_columns, if: -> { title_changed? || composer_changed? }
  before_update :clear_unverified_fingerprint, if: :will_save_change_to_search_text?

  # Pagination
  paginates_per 30

  # Source scopes
  scope :from_pdmx, -> { where(source: "pdmx") }
  scope :from_cpdl, -> { where(source: "cpdl") }
  scope :from_imslp, -> { where(source: "imslp") }
  scope :by_source, ->(source) { where(source: source) if source.present? }

  # Soft delete scopes - use Score.active in public-facing code
  scope :active, -> { where(deleted_at: nil) }
  scope :deleted, -> { where.not(deleted_at: nil) }
  scope :deleted_before, ->(date) { deleted.where("deleted_at < ?", date) }

  def self.catalogue_count
    Rails.cache.fetch("scores/active_count", expires_in: 15.minutes, race_condition_ttl: 10.seconds) { active.count }
  end

  def soft_delete!
    update!(deleted_at: Time.current)
  end

  def restore!
    update!(deleted_at: nil)
  end

  def deleted?
    deleted_at.present?
  end

  # Status enums for normalized fields
  # All use: pending | normalized | not_applicable | failed
  enum :composer_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :composer

  enum :genre_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :genre

  enum :period_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :period

  enum :instruments_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :instruments

  enum :has_vocal_status, {
    pending: "pending",
    normalized: "normalized",
    failed: "failed"
  }, default: :pending, prefix: :has_vocal

  enum :voicing_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :voicing

  enum :grade_status, {
    pending: "pending",
    normalized: "normalized",
    not_applicable: "not_applicable",
    failed: "failed"
  }, default: :pending, prefix: :grade

  enum :extraction_status, {
    pending: "pending",
    extracted: "extracted",
    failed: "failed",
    no_musicxml: "no_musicxml",
    vision_extracted: "vision_extracted"
  }, default: :pending, prefix: :extraction

  enum :rag_status, {
    pending: "pending",      # Waiting for enrichment
    ready: "ready",          # All fields validated, ready for text generation
    templated: "templated",  # search_text generated (LLM)
    indexed: "indexed",      # In vector store, searchable
    failed: "failed",        # Needs investigation
    # rag:mark_ready selects rag_pending without a source filter, and a mapped
    # partner row satisfies its condition — this keeps the paid catalogue out.
    not_applicable: "not_applicable"
  }, default: :pending, prefix: :rag
  # Scopes for filtering
  scope :by_key_signature, ->(key) { where(key_signature: key) if key.present? }
  scope :by_time_signature, ->(time) { where(time_signature: time) if time.present? }
  scope :by_num_parts, ->(parts) { where(num_parts: parts) if parts.present? }

  # Difficulty levels - maps user-friendly names to ABRSM-style pedagogical grades
  # Grades determined by LLM analysis of known repertoire (see NormalizePedagogicalGradeJob)
  DIFFICULTY_LEVELS = {
    "beginner"     => ["Grade 1", "Grade 1-2", "Grade 2"],
    "elementary"   => ["Grade 2-3", "Grade 3", "Grade 1-3", "Grade 2-4"],
    "intermediate" => ["Grade 3-4", "Grade 4", "Grade 3-5", "Grade 4-5"],
    "advanced"     => ["Grade 5", "Grade 5-6", "Grade 4-6", "Grade 6", "Grade 5-7"],
    "expert"       => ["Grade 6-7", "Grade 7", "Grade 6-8", "Grade 7-8", "Grade 8", "Grade 5-8", "Diploma+"]
  }.freeze

  scope :by_difficulty, ->(level) {
    return all if level.blank?
    grades = DIFFICULTY_LEVELS[level.to_s]
    return none unless grades

    where(pedagogical_grade: grades)
  }

  # Length filter - based on page count
  # Short: 1-2 pages (sight reading, warm-ups, encores)
  # Medium: 3-6 pages (standard repertoire)
  # Long: 7+ pages (substantial works)
  scope :by_length, ->(length) {
    return all if length.blank?
    case length.to_s
    when "short" then where(page_count: 1..2)
    when "medium" then where(page_count: 3..6)
    when "long" then where("page_count >= ?", 7)
    else all
    end
  }

  # Genre filter - exact match on normalized genre field.
  # After normalization, genre is a single clean value (e.g., "Mass", "Hymn").
  # Allowlist in HubDataBuilder gates which genres are accessible on hub pages.
  # Uses LOWER() for case-insensitive matching.
  scope :by_genre, ->(genre_name) {
    return all if genre_name.blank?
    where(genre_status: "normalized")
      .where("LOWER(genre) = ?", canonical_hub_genre(genre_name).downcase)
  }

  # Period filter - maps canonical period names to LLM output variants.
  # e.g., "Modern" matches ["Modern", "Contemporary", "20th Century", ...]
  scope :by_period, ->(period_name) {
    return all if period_name.blank?
    variants = HubDataBuilder::PERIODS[period_name]
    return none unless variants

    where(period: variants)
  }

  # Instrument filter for hub pages (uses FTS5 trigram index for fast substring matching)
  # Accepts hub slugs too: "double-bass" must tokenize as two words or it can never match the index
  scope :by_instrument, ->(instrument_name, for_threshold: false) {
    return all if instrument_name.blank?
    needle = instrument_name.to_s.tr("-", " ").downcase
    fts_query = build_fts5_query(needle)
    return all if fts_query.blank?

    # IN materializes every FTS hit. Only the threshold check can stop after a few qualifying rows.
    matched = if for_threshold
      joins("INNER JOIN scores_instruments_fts AS hit ON hit.rowid = scores.id").where("hit.instruments MATCH ?", fts_query)
    else
      where("id IN (SELECT rowid FROM scores_instruments_fts WHERE instruments MATCH ?)", fts_query)
    end
    decoys = HubDataBuilder::INSTRUMENT_DECOYS[needle]
    return matched unless decoys

    matched.where(instruments_without(decoys).matches("%#{needle}%"))
  }

  # The existing hub count is only a plan hint. On sparse hubs or deep pages
  # walking the views index to find enough cards can cost more than sorting.
  DENSE_HUB_MIN = 12_000
  DENSE_HUB_PAGES = 5
  LARGE_FTS_INSTRUMENTS = %w[piano voice keyboard].freeze

  def self.dense_hub_page?(count, page)
    count >= DENSE_HUB_MIN && page.to_i <= DENSE_HUB_PAGES
  end

  scope :by_views_index, -> { from("scores INDEXED BY index_scores_on_views") }

  scope :popular_period_instrument, ->(count:, page:) {
    # These counts already exclude hidden arrangements. Even smaller intersections
    # benefit on the first two pages, before the views scan gets too deep.
    early = count >= 5_000 && page.to_i <= 2
    source = (early || Score.dense_hub_page?(count, page)) ? by_views_index : all
    # Preserve the period index's variant and rowid order for tied cards.
    source.order(views: :desc, period: :asc, id: :asc)
  }

  def self.popular_instrument_hub(instrument, count:, page:)
    # Test the ranked rows directly instead of materializing all FTS hits.
    scope = if dense_hub_page?(count, page)
      active.by_views_index.where(hub_instrument_predicate(instrument))
    else
      active.by_instrument(instrument)
    end
    scope.order(views: :desc, id: :asc)
  end

  def self.instrument_difficulty_hub(instrument, difficulty)
    # Beginner is narrow; these instruments have very large FTS hit lists.
    # Keep deleted_at outside the ID subquery so SQLite starts with the grade index.
    if difficulty == "beginner" || LARGE_FTS_INSTRUMENTS.include?(instrument.downcase)
      matches = by_difficulty(difficulty).where(hub_instrument_predicate(instrument))
      active.where(id: matches.select(:id))
    else
      active.by_instrument(instrument).by_difficulty(difficulty)
    end
  end

  def self.popular_difficulty_hub(instrument, difficulty, page:)
    scope = instrument_difficulty_hub(instrument, difficulty)
    # Keep each hub's existing tie order across the switch back to the grade index.
    last_views_page, tie_order = case [instrument.downcase, difficulty]
    when %w[piano intermediate] then [DENSE_HUB_PAGES, :desc]
    when %w[piano elementary], %w[piano advanced], %w[piano expert], %w[keyboard elementary] then [DENSE_HUB_PAGES, :asc]
    when %w[voice elementary] then [1, :desc]
    when %w[voice intermediate], %w[voice advanced] then [2, :asc]
    else return scope.order_by_popularity
    end

    if page.to_i <= last_views_page
      scope = active.by_views_index.by_difficulty(difficulty).where(hub_instrument_predicate(instrument))
    end
    scope.order(views: :desc, id: tie_order)
  end

  # On a narrow hub, test its rows rather than materializing every catalogue-wide FTS hit.
  # The trigram query ANDs individual words, not necessarily adjacent or in order.
  def self.hub_instrument_predicate(instrument)
    needle = instrument.tr("-", " ").downcase
    raise ArgumentError unless HubDataBuilder::VALID_INSTRUMENTS.include?(needle)

    decoys = HubDataBuilder::INSTRUMENT_DECOYS[needle]
    field = decoys ? instruments_without(decoys) : arel_table[:instruments]
    field.matches_all(needle.split.map { |word| "%#{word}%" })
  end

  # Pricing filter: free (public domain or priceless) vs commercial (partner with price)
  scope :by_pricing, ->(pricing) {
    case pricing
    when "free" then where.not(priced_condition)
    when "commercial" then where(priced_condition)
    else all
    end
  }

  CHRISTMAS_PREDICATE = "LOWER(tags) LIKE '%christmas%' OR LOWER(title) LIKE '%christmas%'".freeze
  scope :christmas, -> { where(CHRISTMAS_PREDICATE) }
  scope :satb_choir, -> { where("instruments LIKE '%SATB%' OR voicing LIKE '%SATB%'") }

  def self.christmas_hub
    # SQLite matches partial indexes by expression. IS TRUE keeps this index
    # out of choir, instrument and sitemap queries, including older app versions.
    active.from("scores INDEXED BY index_scores_christmas_by_views")
          .where("(#{CHRISTMAS_PREDICATE}) IS TRUE")
  end

  def self.christmas_choir_hub(query: nil)
    choir = active.christmas.satb_choir
    # Forcing the choir index on title searches changes tie order on non-popularity sorts.
    return choir.search_by_title(query) if query.present?

    choir.from("scores INDEXED BY index_scores_christmas_choir_by_views")
  end

  # Scoped search by title (case-insensitive, for composer page filtering)
  # Uses FTS5 trigram index for fast substring matching
  scope :search_by_title, ->(query) {
    return all if query.blank?
    fts_query = build_fts5_query(query)
    return all if fts_query.blank?
    where("id IN (SELECT rowid FROM scores_search_fts WHERE title MATCH ?)", fts_query)
  }

  # Forces filters (maps UI labels to num_parts)
  scope :solo, -> { where(num_parts: 1) }
  scope :duet, -> { where(num_parts: 2) }
  scope :trio, -> { where(num_parts: 3) }
  scope :quartet, -> { where(num_parts: 4) }
  scope :ensemble, -> { where("num_parts >= ?", 5) }

  # Voice type filters (choir type based on voicing field)
  # Mixed: contains both soprano/alto AND tenor/bass voices (SATB, SAB, SATBB, etc.)
  scope :mixed_voices, -> { where("voicing LIKE '%S%' AND (voicing LIKE '%T%' OR voicing LIKE '%B%')") }
  # Treble/Women's: only soprano/alto, no tenor/bass (SA, SSA, SSAA)
  scope :treble_voices, -> { where("voicing LIKE '%S%' AND voicing LIKE '%A%' AND voicing NOT LIKE '%T%' AND voicing NOT LIKE '%B%'") }
  # Men's: only tenor/bass, no soprano/alto (TB, TTB, TTBB)
  scope :mens_voices, -> { where("(voicing LIKE '%T%' OR voicing LIKE '%B%') AND voicing NOT LIKE '%S%' AND voicing NOT LIKE '%A%'") }
  # Unison: single melodic line
  scope :unison_voices, -> { where("LOWER(voicing) LIKE '%unison%' OR num_parts = 1") }

  # Shared by BackfillGroupKeysJob#assign_representatives and the search scope's
  # inline subquery (both alias scores as s2) — if the two rankings drift, search
  # picks a row that deduplicate_arrangements hides and the arrangement vanishes.
  #
  # group_rank leads because the rest collapses for Stretta: its titles carry no
  # " - " suffix and its price lives in price_eur, so every member would tie on
  # s2.id. SMD leaves group_rank NULL, hence a constant 99 and an unchanged order.
  GROUP_REPRESENTATIVE_ORDER_SQL = <<~SQL.squish.freeze
    COALESCE(s2.group_rank, 99),
    CASE
      WHEN s2.title NOT LIKE '% - %' THEN 0
      WHEN s2.title LIKE '%Full Score%' THEN 1
      WHEN s2.title LIKE '%Conductor%' THEN 2
      ELSE 3
    END,
    s2.price_usd DESC,
    s2.id
  SQL

  # Search scope using normalized columns for accent-insensitive search
  # "Etudes" matches "Études", "Dvorak" matches "Dvořák"
  # Uses FTS5 trigram index for fast substring matching across title, composer, genre
  # AND matching: all words must appear (in any order)
  #
  # Group-aware: when a part matches (e.g., "Birds of a Feather - Bass"), returns
  # the group representative instead. This ensures search results show
  # one card per arrangement, not 20 cards for each part.
  scope :search, ->(query) {
    return all if query.blank?
    fts_query = build_fts5_query(query)
    return all if fts_query.blank?

    # Subquery for FTS matches
    fts_match = "SELECT rowid FROM scores_search_fts WHERE scores_search_fts MATCH #{connection.quote(fts_query)}"

    # The duplicate_of_id conditions mirror deduplicate_arrangements — if the two
    # drift, search shows a row the listings hide, or hides one they show.
    where(<<~SQL.squish)
      duplicate_of_id IS NULL AND id IN (
        /* Ungrouped matches: include directly */
        SELECT id FROM scores
        WHERE id IN (#{fts_match}) AND group_key IS NULL
        UNION
        /* Grouped matches: include only the representative for each matching group */
        SELECT (
          SELECT s2.id FROM scores s2
          WHERE s2.group_key = matched_groups.group_key
            AND s2.deleted_at IS NULL
            AND s2.duplicate_of_id IS NULL
          ORDER BY #{GROUP_REPRESENTATIVE_ORDER_SQL}
          LIMIT 1
        )
        FROM (
          SELECT DISTINCT s.group_key
          FROM scores s
          WHERE s.id IN (#{fts_match})
            AND s.group_key IS NOT NULL
        ) matched_groups
      )
    SQL
  }

  def self.canonical_hub_genre(value)
    HubDataBuilder::GENRES_BY_SLUG.fetch(value.to_s.parameterize, value)
  end

  # Build FTS5 query with AND semantics
  # "rock & roll" -> "rock" "roll" (AND match, special chars stripped)
  # "Dvořák symphony" -> "dvorak" "symphony" (accent-normalized)
  def self.instruments_without(decoys)
    decoys.inject(arel_table[:instruments].lower) do |node, decoy|
      Arel::Nodes::NamedFunction.new("REPLACE", [ node, Arel::Nodes.build_quoted(decoy), Arel::Nodes.build_quoted(" ") ])
    end
  end

  def self.build_fts5_query(query)
    return "" if query.blank?
    normalized = MusicText.fold(query).downcase
    words = normalized.split.map { |w| w.gsub(/["\(\)\*\-\+\:\^\~\&]/, "") }.reject(&:empty?)
    return "" if words.empty?
    words.map { |w| "\"#{w}\"" }.join(" ")
  end

  # Normalize text for search: strip accents, preserve case
  # "Händel" -> "Handel", "Dvořák" -> "Dvorak", "Größe" -> "Grosse"
  # Used for normalizing title/composer columns and search_by_title scope
  def self.normalize_for_search(text)
    MusicText.fold(text)
  end

  # Derive group_key for SMD ensemble parts
  # "Title (arr. Someone) - Trombone 2" -> "title (arr. someone)|hl-12345678"
  # "Title (arr. Someone) - Pt.3 - Viola" -> "title (arr. someone)|hl-12345678"
  # Returns nil for solo products without instrument suffix
  # Product code from thumbnail_url distinguishes different editions (jazz band vs concert band)
  #
  # Note: Bundle products like "Title (arr. Someone)" without instrument suffix get their
  # group_key set via backfill task which checks if sibling parts exist with same thumbnail.
  def self.derive_group_key(title, thumbnail_url = nil)
    return nil if title.blank?
    return nil unless title.include?(" - ")

    before, _, after = title.rpartition(" - ")
    return nil unless INSTRUMENT_PATTERNS.any? { |pattern| after.match?(pattern) }

    # Strip intermediate segments (Pt.X, Sample Solo) so all parts group together
    before = before.gsub(/ - Pt\.?\s*\d+\s*$/i, "")
    before = before.gsub(/ - Sample Solo$/i, "")

    key = before.downcase.strip

    # Append product code to distinguish different editions (jazz band vs concert band)
    if (product_code = extract_product_code(thumbnail_url))
      key = "#{key}|#{product_code}"
    end

    key
  end

  # Derive group_key for bundle products (used by backfill task)
  # Only returns a key if the bundle's thumbnail matches existing grouped parts
  def self.derive_bundle_group_key(title, thumbnail_url)
    return nil if title.blank? || thumbnail_url.blank?
    return nil if title.include?(" - ") # Has instrument suffix, use derive_group_key instead
    return nil unless title.match?(/\(arr\.[^)]+\)\s*$/i) # Must have arranger

    product_code = extract_product_code(thumbnail_url)
    return nil unless product_code

    # Check if parts with this product code exist
    potential_key = "#{title.downcase.strip}|#{product_code}"
    return potential_key if where(group_key: potential_key).exists?

    nil
  end

  # A title+code match alone is unsafe — shared HL folio codes also link distinct
  # SKUs (choir vocal scores, audio tracks). Callers must gate on category match
  # and candidate uniqueness, see BackfillGroupKeysJob#assign_parent_keys.
  def self.derive_parent_group_key(title, thumbnail_url)
    return nil if title.blank? || thumbnail_url.blank?
    return nil if title.include?(" - ")

    product_code = extract_product_code(thumbnail_url)
    return nil unless product_code

    potential_key = "#{title.downcase.strip}|#{product_code}"
    where(group_key: potential_key).exists? ? potential_key : nil
  end

  # Extract HL product code from SMD thumbnail URL
  # "https://img.sheetmusic.direct/catalogue/product/hl-07013386-md.jpg" -> "hl-07013386"
  def self.extract_product_code(thumbnail_url)
    return nil if thumbnail_url.blank?
    thumbnail_url[/hl-\d+/]
  end

  # Deduplicate SMD arrangements: show one card per group_key
  # Uses pre-computed is_group_representative column (set by backfill_group_keys task)
  # Ungrouped scores (group_key IS NULL) always included
  #
  # Note: For search results, deduplication happens in the search scope itself.
  # This scope is for non-search listings (browsing all scores, filtering by source, etc.)
  # duplicate_of_id belongs here, not only in the caller: an ungrouped suppressed
  # row satisfies the group_key IS NULL branch and would come through untouched.
  scope :deduplicate_arrangements, -> {
    # IS 1 keeps the exact boolean test without inviting SQLite to union the
    # representative-only partial index with every ungrouped row before filtering.
    not_duplicate.where("scores.group_key IS NULL OR scores.is_group_representative IS ?", 1)
  }

  # SMD arrangement representatives = the commercial buy pages listed in the sitemap.
  # Shared by config/sitemap.rb and its spec so the scoping can't drift.
  scope :smd_group_representatives, -> { where(source: "smd", is_group_representative: true) }

  # The Stretta pages worth submitting: representatives that are actually reachable
  # from inside the site, either on an ensemble hub or from a free score's buy box.
  # All 254,329 representatives would be half a million URLs across two locales, most
  # of them orphans — a sitemap of pages nothing links to is a crawl-budget request
  # with nothing behind it.
  scope :stretta_sitemap_pages, -> {
    linked = ScoreStrettaMatch.where(suppressed: false).select(:stretta_score_id)
    where(source: "stretta", is_group_representative: true, available_for_sale: true)
      .where(arel_table[:smd_category].not_eq(nil).or(arel_table[:id].in(linked.arel)))
  }

  # Refresh order for SmdRefreshJob: never-crawled first, then oldest crawl.
  # Stamping last_crawled_at as we go is what makes a chunked run resumable.
  # SQLite sorts NULLs first on a plain ASC, which is exactly the order we want —
  # and unlike an expression it lets the (source, last_crawled_at) index serve the
  # sort instead of building a temp B-tree over every SMD row on each run.
  # :id breaks the tie while every row is still NULL, so the queue cannot reshuffle.
  # Among never-crawled rows, ungrouped ones go first: they carry their own buy button and take 76% of
  # affiliate clicks, so their prices are the ones users see. The tie-break collapses to 0 once every
  # row has been crawled, so members are delayed, never starved. It costs
  # index_scores_on_source_and_last_crawled_at as a covering index and sorts in a temp b-tree instead
  # (29ms -> 164ms on 315k rows) — irrelevant at two calls a day, but do not put this on a hot path.
  scope :smd_stalest_first, lambda {
    where(source: "smd").order(
      Arel.sql("last_crawled_at, CASE WHEN last_crawled_at IS NULL AND group_key IS NOT NULL THEN 1 ELSE 0 END"), :id
    )
  }

  # Get all other parts in this score's arrangement group
  def grouped_parts
    return Score.none if group_key.blank?
    Score.active.where(group_key: group_key).where.not(id: id).order(:title)
  end

  # Select among the visible siblings, not the current page or the search representative.
  # Repeated scores stay together before the instruments; repeated bare titles stay neutral.
  def grouped_part_links
    parts = grouped_parts.to_a
    roles = smd? ? parts.map(&:smd_part_role) : []
    counts = roles.tally
    main, remaining = parts.zip(roles).partition { |_, role| role && role.kind != :audio && counts[role] == 1 }
    scores, others = remaining.partition { |_, role| role&.score? }
    [main, scores + others]
  end

  # Check if this score has other parts in its group
  def has_grouped_parts?
    group_key.present? && grouped_parts.exists?
  end

  # The active representative (buy page) this hidden member should canonicalize to,
  # so Google consolidates crawl signals onto the rep instead of indexing thin
  # near-duplicate part pages. Returns nil for non-members and when no active rep
  # exists, so callers fall back to the self-canonical rather than emit a broken one.
  def group_representative
    return nil if group_key.blank? || is_group_representative
    Score.active.find_by(group_key: group_key, is_group_representative: true)
  end

  # The page this one should canonicalise to: the winner of a cross-source
  # duplicate first, otherwise its group's visible representative.
  def canonical_score
    winner = duplicate_of
    return winner if winner && winner.deleted_at.nil?

    group_representative
  end

  # The row this one duplicates. Suppression is a foreign key, not a deletion:
  # the loser keeps its page and the next converge can reverse the decision.
  belongs_to :duplicate_of, class_name: "Score", optional: true
  has_many :duplicates, class_name: "Score", foreign_key: :duplicate_of_id,
           dependent: :nullify, inverse_of: :duplicate_of

  scope :not_duplicate, -> { where(duplicate_of_id: nil) }

  # The *_match_links pair must stay unscoped: dependent cleanup has to remove
  # suppressed rows too (purge contract). Display therefore reads through its own
  # scoped association, which also makes the editions preloadable.
  has_many :smd_match_links, class_name: "ScoreSmdMatch", dependent: :delete_all
  has_many :smd_match_targets, class_name: "ScoreSmdMatch", foreign_key: :smd_score_id,
           dependent: :delete_all, inverse_of: :smd_score
  has_many :shown_smd_matches, -> { where(suppressed: false).order(:rank) },
           class_name: "ScoreSmdMatch", inverse_of: :score
  # Professional SMD editions of this free score (BackfillSmdMatchesJob)
  has_many :professional_editions, -> { active }, through: :shown_smd_matches, source: :smd_score

  has_many :stretta_match_links, class_name: "ScoreStrettaMatch", dependent: :delete_all
  has_many :stretta_match_targets, class_name: "ScoreStrettaMatch", foreign_key: :stretta_score_id,
           dependent: :delete_all, inverse_of: :stretta_score
  has_many :shown_stretta_matches, -> { where(suppressed: false).order(:rank) },
           class_name: "ScoreStrettaMatch", inverse_of: :score
  # Publisher editions of this free score at Stretta (BackfillStrettaMatchesJob)
  has_many :stretta_editions, -> { active }, through: :shown_stretta_matches, source: :stretta_score

  # What distinguishes this row from its siblings.
  # SMD encodes it in the title ("… (arr. Holmes) - Trombone 2"), Stretta in the
  # itemtype ("Einzelstimme Trompete 1") — without the second branch every chip on
  # a Stretta set reads the same generic label.
  def part_name
    suffix = part_suffix
    return suffix if smd? || suffix

    itemtype = stretta_metadata&.dig("itemtype").presence
    return itemtype if itemtype

    I18n.t("score.set_label", default: "Set") if group_key.present?
  end

  SmdPartRole = Data.define(:kind, :qualifier) do
    def score?
      %i[score full_score conductor_score conductor_full_score score_and_parts].include?(kind)
    end
  end

  # Only an explicit suffix identifies a score. A bare title is an edition, not
  # proof of a set. An audio category vetoes either claim; other parts keep their names.
  def smd_part_role
    return unless smd? && title.present?

    kind = case part_suffix&.squish
    when nil then :edition
    when /\AScore\z/i then :score
    when /\AFull Score(?: \(([^()]+)\))?\z/i
      qualifier = Regexp.last_match(1)&.strip
      return if qualifier == ""
      :full_score
    when /\AConductor(?:['’]s)? Score\z/i then :conductor_score
    when /\AConductor Score \(Full Score\)\z/i then :conductor_full_score
    # A title refresh can precede regrouping, so retain explicit pack labels in the interim.
    when /\A(?:Full )?Score (?:and|&) Parts\z/i then :score_and_parts
    when /\ASet of Parts\z/i then :set_of_parts
    end
    return unless kind
    return SmdPartRole.new(:audio, nil) if smd_category&.match?(/audio/i)

    SmdPartRole.new(kind, qualifier)
  end

  # Instrument family patterns for grouping parts
  # Order matters: more specific patterns first
  INSTRUMENT_FAMILIES = {
    "Brass" => /trumpet|trombone|horn|tuba|euphonium|cornet|flugelhorn|baritone(?! sax)/i,
    "Woodwinds" => /flute|clarinet|oboe|bassoon|sax|piccolo|recorder/i,
    "Strings" => /violin|viola|cello|bass(?! clar)|harp|string|fiddle/i,
    "Percussion" => /percussion|drums?|timpani|mallet|vibes|bell|chime|xylophone|marimba|glock|conga|bongo|tambourine|triangle|cymbal|snare|tom|shaker|cabasa/i,
    "Keys" => /piano|keyboard|organ|synth|celesta/i,
    "Guitar" => /guitar|banjo|mandolin|ukulele|dobro/i,
    "Vocal" => /voice|vocal|soprano|alto|tenor|choir|chorus|satb|ssab|ssaa|sab|ssa|ttbb|tb\b/i
  }.freeze

  def part_family(role)
    return role.score? ? "Score" : "Other" if role

    name = part_name
    return "Other" if name.blank?
    # Keep Stretta's broad score prefix, but not for SMD's "Full Performance" and similar titles.
    return smd? ? "Other" : "Score" if name.match?(/^(full|conductor|score)/i)

    INSTRUMENT_FAMILIES.each do |family, pattern|
      return family if name.match?(pattern)
    end
    "Other"
  end

  # Count all active siblings, including hidden parts outside the page's filters.
  # A singleton has no badge; a multi-row set can have zero titled parts.
  def self.card_part_counts(scores)
    keys = scores.filter_map { |score| score.group_key.presence }.uniq
    return {} if keys.empty?

    members = arel_table[:id].count
    titled = members.filter(arel_table[:title].matches("% - %"))
    groups = active.where(group_key: keys).group(:group_key).having(members.gt(1))
                   .pluck(:group_key, members, titled)
                   .to_h { |key, total, parts| [key, [total, parts]] }

    scores.each_with_object({}) do |score, counts|
      total, parts = groups[score.group_key]
      counts[score.id] = score.stretta? ? total : parts if total
    end
  end

  # Counts what the card advertises as "N parts". SMD marks a part by the title
  # suffix, Stretta by having siblings at all.
  def group_parts_count
    return 1 if group_key.blank?

    scope = Score.active.where(group_key: group_key)
    stretta? ? scope.count : scope.where("title LIKE '% - %'").count
  end

  # Sorting scopes
  # Popularity = views only. Favorites field reserved for future Pro user favorites.
  scope :order_by_popularity, ->(unfiltered_period: nil, page: nil, hub_count: nil) {
    reverse_ties = %w[Romantic Modern].include?(unfiltered_period)
    if hub_count
      # Period and ensemble predicates can be applied directly to ranked rows.
      source = Score.dense_hub_page?(hub_count, page) ? by_views_index : all
      return source.order(views: :desc, id: :desc) if reverse_ties
      return source.order(views: :desc, period: :asc, id: :asc) if unfiltered_period

      return source.order(views: :desc, id: :asc)
    end

    ranked = order(views: :desc)
    return ranked unless reverse_ties

    # Only hint that matches are common when a views scan can stop after one
    # page. Use its reverse rowid tie order on later, period-indexed pages too.
    ranked = ranked.order(id: :desc)
    return ranked if page.to_i > 1

    variants = HubDataBuilder::PERIODS.fetch(unfiltered_period)
    ranked.unscope(where: :period).where("likely(scores.period IN (?))", variants)
  }
  scope :order_by_newest, -> { order(created_at: :desc) }
  scope :order_by_title, -> { order(title: :asc) }
  scope :order_by_composer, -> { order(composer: :asc) }

  # Helper method to get first key signature (some scores have multiple)
  def primary_key_signature
    current_key_signature&.split(",")&.first&.strip
  end

  # Primary instrument for display on score cards
  # SMD scores have curated main_instrument; others need extraction/normalization
  def primary_instrument
    # SMD scores have curated categories - use as-is (except non-informative "Other")
    if main_instrument.present?
      return nil if main_instrument == "Other"
      return main_instrument
    end

    # For other sources, extract from instruments field
    return nil if instruments.blank?

    normalize_instruments_for_display(instruments)
  end

  # Helper method to get first time signature
  def primary_time_signature
    current_time_signature&.split(",")&.first&.strip
  end

  # Effective tempo: prefer metronome mark, fall back to estimated from text
  # Use this instead of tempo_bpm directly to include estimated tempos
  def effective_tempo
    current_tempo_bpm || (estimated_tempo_bpm if extraction_extracted?)
  end

  # Effective duration: prefer Python-calculated, fall back to Ruby-estimated
  # Use this instead of duration_seconds directly to include estimated durations
  def effective_duration
    duration_seconds || estimated_duration_seconds if extraction_extracted?
  end

  # Helper to parse genre field (filters out NA/N/A values)
  # Before normalization: parses hyphen-delimited tags
  # After normalization: returns single-element array with clean genre
  def genre_list
    return [] if genre.blank? || genre.upcase.in?(%w[NA N/A])
    genre.include?("-") ? genre.split("-").map(&:strip).reject(&:blank?) : [genre]
  end

  # Helper to parse tags array (filters out NA/N/A values)
  def tag_list
    (tags&.split("-")&.map(&:strip) || []).reject { |t| t.blank? || t.upcase.in?(%w[NA N/A]) }
  end

  # Check if downloadable files exist
  def has_mxl?
    mxl_path.present? && mxl_path != "N/A"
  end

  def has_pdf?
    pdf_path.present? && pdf_path != "N/A"
  end

  def has_midi?
    mid_path.present? && mid_path != "N/A"
  end

  # Source helpers
  def pdmx?
    source == "pdmx"
  end

  def cpdl?
    source == "cpdl"
  end

  def imslp?
    source == "imslp"
  end

  def external?
    cpdl? || imslp?
  end

  def openscore?
    source&.start_with?("openscore")
  end

  def smd?
    source == "smd"
  end

  def stretta?
    source == "stretta"
  end

  def display_title
    [title, catalog_number.presence].compact.join(", ")
  end

  # Derived from has_vocal (set by LLM normalizer)
  def is_instrumental?
    has_vocal == false
  end

  # Vocal score with non-vocal parts (piano, orchestra, etc.)
  def has_accompaniment?
    has_vocal && instruments.present?
  end

  # For CPDL scores, return the file URL
  # Note: CPDL pdf_path already contains full URLs
  def cpdl_file_url(filename)
    return nil unless cpdl? && filename.present?
    filename
  end

  # For IMSLP scores, generate file URLs via Special:IMSLPImageHandler (requires cookie)
  def imslp_file_url(filename)
    return nil unless imslp? && filename.present? && external_id.present?
    # IMSLP uses underscores for spaces (MediaWiki convention).
    # encode_www_form_component encodes spaces as +, which IMSLP interprets literally.
    encoded_filename = URI.encode_www_form_component(filename).gsub("+", "_")
    "https://imslp.org/wiki/Special:IMSLPImageHandler/#{external_id}/#{encoded_filename}"
  end

  # Get the full PDF URL for external scores
  def pdf_url
    return nil unless has_pdf?

    case source
    when "cpdl"
      cpdl_file_url(pdf_path)
    when "imslp"
      imslp_file_url(pdf_path)
    else
      pdf_path
    end
  end

  # Get the full MusicXML URL/path
  def mxl_url
    return nil unless has_mxl?

    case source
    when "cpdl"
      cpdl_file_url(mxl_path)
    when "imslp"
      imslp_file_url(mxl_path)
    when "pdmx"
      Rails.application.config.x.pdmx_path.join(mxl_path.delete_prefix("./")).to_s
    when "openscore-lieder"
      OpenscoreImporter.root_path.join(mxl_path.delete_prefix("./")).to_s
    when "openscore-quartets"
      OpenscoreQuartetsImporter.root_path.join(mxl_path.delete_prefix("./")).to_s
    else
      mxl_path
    end
  end

  # Get the full MIDI URL for external scores
  def mid_url
    return nil unless has_midi?

    case source
    when "cpdl"
      cpdl_file_url(mid_path)
    when "imslp"
      imslp_file_url(mid_path)
    else
      mid_path
    end
  end

  # Get larger preview image URL from thumbnail URL
  # - PDMX/MuseScore: strips @WIDTHxHEIGHT suffix (score_0.png@300x420 -> score_0.png)
  # - IMSLP: uses same URL (CDN generates one size per PDF)
  def thumbnail_url_original
    return nil unless thumbnail_url.present?

    if imslp?
      # IMSLP PDF previews: same URL for all sizes (CDN-generated)
      thumbnail_url
    else
      # PDMX/MuseScore: remove @WIDTHxHEIGHT suffix
      thumbnail_url.sub(/@\d+x\d+/, "")
    end
  end

  # ─────────────────────────────────────────────────────────────────
  # Download & File Availability
  # ─────────────────────────────────────────────────────────────────

  def has_downloads?
    has_pdf? || has_midi? || has_mxl?
  end

  # Returns array of available download formats: [:pdf, :midi, :mxl]
  def available_formats
    formats = []
    formats << :pdf if has_pdf?
    formats << :midi if has_midi?
    formats << :mxl if has_mxl?
    formats
  end

  # ─────────────────────────────────────────────────────────────────
  # Metadata Presence Checks (for conditional rendering)
  # ─────────────────────────────────────────────────────────────────

  def has_music_details?
    voicing.present? ||
      current_key_signature.present? ||
      current_time_signature.present? ||
      current_num_parts.to_i.positive? ||
      language.present? ||
      instruments.present? ||
      page_count.to_i.positive? ||
      complexity.to_i.positive? ||
      rating.to_f.positive?
  end

  def has_about_info?
    editor.present? || license.present? || cpdl_number.present? || posted_date.present?
  end

  def has_stats?
    views.to_i.positive? || favorites.to_i.positive?
  end

  # RAG needs normalized data: instrumentation + identity
  def ready_for_rag?
    has_voicing = voicing_normalized? && voicing.present?
    has_instruments = instruments_normalized? && instruments.present?
    has_composer = composer_normalized? && composer.present? && composer != "NA"
    has_genre = genre_normalized? && genre.present?

    (has_voicing || has_instruments) && (has_composer || has_genre)
  end

  # chord_span only meaningful for solo keyboard/harp (reliable semitone measurement)
  # Not for: vocals, chamber music, guitar (fret measurement unreliable)
  def chord_span_applicable?
    return false if has_vocal
    return false if instruments.blank?
    return false if instruments.include?(",")

    instruments.downcase.match?(/piano|organ|harpsichord|clavichord|keyboard|harp/)
  end

  private

  def part_suffix
    title.rpartition(" - ").last if title&.include?(" - ")
  end

  # A manual edit has no known inputs. Regeneration explicitly assigns the
  # fingerprint even when those inputs (and therefore the digest) are unchanged.
  def clear_unverified_fingerprint
    self.search_text_fingerprint = nil unless search_text_fingerprint_came_from_user?
  end

  # Ensemble keywords that should be shown as-is (not reduced to single instrument)
  ENSEMBLE_KEYWORDS = %w[orchestra orchestral band ensemble chamber].freeze

  # Known instrument names we can confidently display
  KNOWN_INSTRUMENTS = %w[
    piano organ harpsichord keyboard clavichord
    guitar lute harp mandolin banjo ukulele
    violin viola cello bass contrabass
    flute oboe clarinet bassoon recorder
    trumpet trombone horn tuba
    percussion drums timpani
    accordion harmonica
  ].freeze

  def normalize_instruments_for_display(raw_instruments)
    normalized = raw_instruments.downcase.strip

    # Check for ensemble keywords first
    ENSEMBLE_KEYWORDS.each do |keyword|
      return keyword.capitalize if normalized.include?(keyword)
    end

    # Check for "a cappella" - keep as-is
    return "A cappella" if normalized.include?("a cappella") || normalized.include?("acappella")

    # Split by common delimiters
    parts = raw_instruments.split(/[,;]/).map(&:strip).reject(&:blank?)

    # Check for voice part codes (SATB, SSA, SS, etc.) - only S, A, T, B letters
    first_part_clean = parts.first&.downcase&.gsub(/\s+/, "")
    if first_part_clean&.match?(/\A[satb]+\z/)
      # 3+ voice parts = Choir, 2 = Vocal (duet), 1 = skip
      return "Choir" if first_part_clean.length >= 3
      return "Vocal" if first_part_clean.length == 2
    end

    # Check for "Solo S", "Solo A", etc. (solo voice)
    if parts.first&.match?(/^solo\s+[satb]/i)
      # If accompanied, show "Voice & [accompaniment]"
      if parts.size > 1 && parts[1]&.match?(/piano|organ|keyboard/i)
        return "Voice & Piano"
      end
      return "Voice"
    end

    # If 3+ distinct instruments, it's an ensemble
    if parts.size >= 3
      return "Ensemble"
    end

    # For voice + accompaniment combinations (2 parts)
    if parts.size == 2
      voice_part = parts.find { |p| p.match?(/voice|vocal|singer|soprano|alto|tenor|bass|baritone/i) }
      if voice_part
        other_part = (parts - [voice_part]).first
        accompaniment = case other_part&.downcase
        when /piano|keyboard/ then "Piano"
        when /organ/ then "Organ"
        when /guitar/ then "Guitar"
        when /lute/ then "Lute"
        when /harp/ then "Harp"
        else nil
        end
        return "Voice & #{accompaniment}" if accompaniment
      end
    end

    # Only return known instrument names, otherwise nil (no badge)
    first_part = parts.first&.downcase
    return nil if first_part.blank?

    # Check for exact match or word boundary match (e.g., "piano 4-hands" matches "piano")
    KNOWN_INSTRUMENTS.each do |instrument|
      if first_part == instrument || first_part.match?(/\b#{instrument}\b/)
        return instrument.capitalize
      end
    end

    # Unknown pattern - don't show badge
    nil
  end

  def update_normalized_search_columns
    self.title_search_normalized = self.class.normalize_for_search(title)
    self.composer_search_normalized = self.class.normalize_for_search(composer)
  end

  def instrument_context_changed?
    saved_change_to_instruments? || saved_change_to_has_vocal?
  end

  def apply_extraction_context!
    return if chord_span_applicable? || max_chord_span.nil?
    update_columns(max_chord_span: nil)
  end

  def enforce_chord_span_applicability
    self.max_chord_span = nil unless chord_span_applicable?
  end
end
