# frozen_string_literal: true

# Public facts for the score page and search text. A failed retry leaves the
# previous measurements in place; a successful one can leave an old error.
module Score::MusicFacts
  def current_key_signature
    key_signature if signatures_usable?
  end

  def current_time_signature
    time_signature if signatures_usable?
  end

  def current_num_parts
    num_parts unless retained_music21_version?
  end

  def current_tempo_marking
    tempo_marking if extracted_markings?
  end

  def current_tempo_bpm
    tempo_bpm if extracted_markings?
  end

  def current_lyrics_language
    lyrics_language if extracted_markings?
  end

  def current_computed_difficulty
    computed_difficulty if extraction_extracted?
  end

  # Vision writes has_vocal before SMD's separate normalization step.
  def vocal_classification_usable?
    !failed_smd_vision? || has_vocal_normalized?
  end

  private

  # Imports can supply signatures and part count. A retained music21 version
  # means they may have been overwritten; there is no per-field provenance.
  def retained_music21_version?
    !extraction_extracted? && music21_version.present?
  end

  def signatures_usable?
    !retained_music21_version? && !failed_smd_vision?
  end

  def failed_smd_vision?
    smd? && extraction_failed?
  end

  # Preview vision can read markings, not measure the whole score.
  def extracted_markings?
    extraction_extracted? || extraction_vision_extracted?
  end
end
