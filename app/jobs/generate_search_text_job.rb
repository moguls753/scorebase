# frozen_string_literal: true

# Generates search_text for RAG indexing using LLM.
# Processes active scores marked ready (also templated with force: true).
# Stretta imports are opt-in and use the original edition data instead.
#
# Usage:
#   GenerateSearchTextJob.perform_later
#   GenerateSearchTextJob.perform_later(limit: 100, backend: :deepseek)
#   GenerateSearchTextJob.perform_later(model: "deepseek-v4-flash")
#   GenerateSearchTextJob.perform_later(scope: "priority")  # balanced instrument sampling
#   GenerateSearchTextJob.perform_later(force: true)        # regenerate already-templated
#   GenerateSearchTextJob.perform_later(scope: "stretta", limit: 10, backend: :lmstudio, model: "local")
#
class GenerateSearchTextJob < ApplicationJob
  queue_as :rag

  # Default model: deepseek-v4-flash (DeepSeek V4 Flash, non-thinking mode).
  # Picked over Groq llama-4-scout and OpenAI gpt-4.1-mini after the harness —
  # DeepSeek adds piece-specific musical features (named tunes, dance movement
  # names, work nicknames) that improve embedding distinctiveness for semantic
  # search. V4-Pro was tested 2026-04-27 — not decisively better, ~5x slower,
  # ~3x cost; rejected. See docs/semantic-search-todo.md run log.
  # Pinned to the explicit name (was "deepseek-chat" alias which retires 2026-07-24).
  DEFAULT_MODEL = "deepseek-v4-flash"

  # Priority scope for testing - covers main user types with instrument diversity
  # Balanced sampling: LIMIT/4 from each category
  PRIORITY_CATEGORIES = [
    "voicing = 'SATB'",
    "instruments LIKE '%Guitar%'",
    "voicing LIKE 'Solo%'",
    "(composer LIKE '%Bach%' OR composer LIKE '%Mozart%' OR composer LIKE '%Handel%')"
  ].freeze

  def perform(limit: nil, backend: nil, model: nil, scope: nil, force: false)
    if scope.to_s == "stretta" && [limit, backend, model].any?(&:blank?)
      raise ArgumentError, "Stretta generation requires explicit LIMIT, BACKEND and MODEL"
    end

    limit ||= 100
    backend ||= :deepseek
    model ||= DEFAULT_MODEL
    raise ArgumentError, "limit must be a positive integer" unless limit.is_a?(Integer) && limit.positive?

    eligible = eligible_scores(scope, force)
    ids = eligible_ids(eligible, limit, scope)

    log_start(ids.size, backend, model, scope, force)
    return if ids.empty?

    client = LlmClient.new(backend: backend, model: model)
    generator = SearchTextGenerator.new(client: client)
    stats = { templated: 0, failed: 0, skipped: 0 }

    ids.each_with_index do |id, i|
      score = eligible.find_by(id: id)
      unless score
        stats[:skipped] += 1
        next
      end

      expected = score.slice(:id, :source, :external_id, :rag_status, :search_text, :search_text_fingerprint, :search_text_generated_at)
      result = generator.generate(score)

      if !save_result(expected, result, generator)
        stats[:skipped] += 1
        logger.info "[GenerateSearchText] #{i + 1}. Skipped #{id}: generation inputs or state changed"
      elsif result.success?
        stats[:templated] += 1
        logger.info "[GenerateSearchText] #{i + 1}. #{score.title&.truncate(40)} ✓"
      else
        stats[:failed] += 1
        reason = result.error || result.issues.join(", ")
        logger.warn "[GenerateSearchText] #{i + 1}. #{score.title&.truncate(40)} ✗ #{reason}"
      end

      sleep 0.1 if backend != :lmstudio
    end

    log_complete(stats)
  end

  private

  def eligible_scores(scope, force)
    case scope.to_s
    when "stretta"
      raise ArgumentError, "Stretta generation only supports new texts" if force

      Score.active.where(source: "stretta", rag_status: %w[not_applicable ready], search_text: [nil, ""])
           .where("json_type(stretta_metadata, '$.raw_title') = 'text' AND trim(json_extract(stretta_metadata, '$.raw_title')) != ''")
           .order(:id)
    when "", "priority"
      # Even after a generic reset, Stretta must remain opt-in.
      Score.active.where(rag_status: force ? %w[ready templated] : "ready").where("source IS NOT ?", "stretta")
    else
      raise ArgumentError, "Unknown generation scope: #{scope}"
    end
  end

  def eligible_ids(base, limit, scope)
    return base.limit(limit).pluck(:id) unless scope.to_s == "priority"

    # Balanced sampling: distribute limit evenly across categories
    per_category = (limit.to_f / PRIORITY_CATEGORIES.size).ceil
    PRIORITY_CATEGORIES.flat_map do |cat_sql|
      base.where(cat_sql).limit(per_category).pluck(:id)
    end.uniq.first(limit)
  end

  # Never hold a write lock during generation. A competing edit to the text
  # itself matters even when its prompt is unchanged.
  def save_result(expected, result, generator)
    Score.transaction do
      score = Score.active.lock.find_by(expected)
      next false unless score && result.fingerprint && generator.fingerprint(score) == result.fingerprint

      if result.success?
        score.update!(search_text: result.description, search_text_fingerprint: result.fingerprint,
                      search_text_generated_at: Time.current, rag_status: :templated)
      else
        score.update!(rag_status: :failed)
      end
    end
  end

  def log_start(count, backend, model, scope, force)
    mode = force ? "(force regenerate)" : "(new only)"
    model_name = model.split("/").last  # strips org prefix if present (e.g. "meta-llama/llama-4-scout..." → "llama-4-scout...")
    scope_info = scope.present? ? "[#{scope}] " : ""
    logger.info "[GenerateSearchText] #{scope_info}Processing #{count} scores with #{backend}/#{model_name} #{mode}"
  end

  def log_complete(stats)
    logger.info "[GenerateSearchText] Complete: #{stats[:templated]} templated, #{stats[:failed]} failed, #{stats[:skipped]} skipped"
  end
end
