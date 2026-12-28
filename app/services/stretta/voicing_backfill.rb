# frozen_string_literal: true

module Stretta
  class VoicingBackfill
    STATE_FIELDS = %w[id external_id updated_at voicing smd_category voicing_status has_vocal has_vocal_status
                      is_instrumental instruments instruments_status].freeze

    def self.run(id:, approval:)
      scores = Score.active.not_duplicate.where(source: "stretta", is_instrumental: [nil, false], has_vocal: true,
                                                 voicing: Instruments::ENSEMBLE_DEFAULTS.values.uniq)
                    .select(*STATE_FIELDS, :stretta_metadata)
      return { candidates: scores.find_each.count { |score| correction(score) } } unless id

      score = scores.find_by(id: id)
      changes = correction(score) if score
      return { candidates: 0 } unless changes

      # Matching old defaults cannot prove provenance. Bind individual review to
      # the exact evidence and proposal, not just the ID or a crawl timestamp.
      state = score.attributes_before_type_cast.slice(*STATE_FIELDS)
      raw = score.stretta_metadata_before_type_cast
      fingerprint = Digest::SHA256.hexdigest(JSON.generate([state, raw, changes]))
      return { candidates: 1, fingerprint: fingerprint } unless approval
      return { updated: 0 } unless approval == fingerprint

      # A typed WHERE would re-encode JSON and reformat SQLite's millisecond timestamps.
      # Bind the original text and keep it out of SQL logs.
      updated = Score.logger.silence do
        scores.where(state.except("updated_at"))
              .where("stretta_metadata = ? AND updated_at = ?", raw, state.fetch("updated_at"))
              .update_all(changes.merge(updated_at: Time.current))
      end
      { updated: updated }
    end

    def self.correction(score)
      return unless score.id.positive? && Score::Commercial::NUMERIC_PARTNER_ID.match?(score.external_id)

      raw = score.stretta_metadata_before_type_cast
      return unless raw.is_a?(String) && raw.valid_encoding?

      metadata = JSON.parse(raw, allow_duplicate_key: false)
      return unless metadata.is_a?(Hash) && metadata["instrument"].is_a?(String)

      scoring = metadata["instrument"]
      code = Instruments.voicing(scoring, exact_only: true)
      return unless code && !Instruments.bracket_voicing(scoring)

      previous = Instruments.ensemble_default(scoring)
      return unless previous && previous != code

      expected = ProductMapper.instrument_attributes(scoring, voicing: previous)
      return unless expected.all? { |key, value| score[key] == value }

      { voicing: code, smd_category: Instruments.hub_category(scoring, code: code) }
    rescue JSON::ParserError
      nil
    end
    private_class_method :correction
  end
end
