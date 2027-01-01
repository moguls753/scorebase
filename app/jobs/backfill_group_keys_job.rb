class BackfillGroupKeysJob < ApplicationJob
  queue_as :default

  # Idempotent, so a transient SQLite lock can safely retry from scratch
  retry_on ActiveRecord::StatementInvalid, wait: :polynomially_longer, attempts: 3

  # Score requires this separator for parts and rejects it for both kinds of
  # bare listing. Keep NULL titles in the latter pass for stale-key cleanup.
  PART_TITLE_SQL = "COALESCE(instr(title, ' - '), 0) > 0".freeze

  def perform
    scope = Score.where(source: "smd").select(:id, :title, :thumbnail_url, :group_key, :smd_category, :deleted_at)
    listings = scope.where.not(PART_TITLE_SQL)
    split_keys = Set.new
    # Keep old listing keys until confirmed or cleared, never as category evidence.
    pending_keys = {}
    stats = {}
    durations = {
      parts: elapsed_ms { stats[:part_keys] = assign_part_keys(scope.where(PART_TITLE_SQL)) },
      bundles: elapsed_ms { stats[:bundle_keys] = assign_bundle_keys(listings, split_keys, pending_keys) },
      parents: elapsed_ms { stats[:parent_keys] = assign_parent_keys(listings, split_keys, pending_keys) },
      stale: elapsed_ms { stats[:part_keys] += clear_stale_keys(listings, pending_keys) },
      representatives: elapsed_ms { stats[:representatives] = assign_representatives(split_keys: split_keys) }
    }
    logger.info "[BackfillGroupKeys] #{stats} durations_ms=#{durations}"
    stats
  end

  # A regroup import has no SMD split keys. It must not re-elect or demote SMD rows.
  def assign_stretta_representatives
    assign_representatives(split_keys: [], source: "stretta")
  end

  private

  def elapsed_ms(&)
    ActiveSupport::Benchmark.realtime(:millisecond, &)
  end

  # One atomic UPDATE for promotions and demotions. CASE maps missing winners
  # to NULL; IS NOT compares the actual flag (including false) and avoids
  # rewriting unchanged rows under a database-wide lock.
  #
  # Match search's suppression rule only for separated packs. One JSON bind avoids
  # SQLite's variable limit; materialize the ranking once for both SET and WHERE.
  def assign_representatives(split_keys:, source: nil)
    source_filter = "AND source = :source" if source
    winner_flag = "CASE WHEN id IN (SELECT id FROM winners) THEN 1 ELSE NULL END"
    sql = <<~SQL.squish
      WITH winners(id) AS MATERIALIZED (
        SELECT (
          SELECT s2.id FROM scores s2
          WHERE s2.group_key = groups.group_key
            AND s2.deleted_at IS NULL
            #{source_filter}
            AND (s2.duplicate_of_id IS NULL OR s2.source IS NOT 'smd'
                 OR s2.group_key NOT IN (SELECT value FROM json_each(:split_keys)))
          ORDER BY #{Score::GROUP_REPRESENTATIVE_ORDER_SQL}
          LIMIT 1
        )
        FROM (
          SELECT DISTINCT group_key FROM scores
          WHERE group_key IS NOT NULL AND deleted_at IS NULL #{source_filter}
        ) groups
      )
      UPDATE scores
      SET is_group_representative = #{winner_flag}
      WHERE is_group_representative IS NOT #{winner_flag}
        #{source_filter}
    SQL
    Score.connection.update(Arel.sql(sql, source: source, split_keys: split_keys.to_a.to_json))
  end

  def assign_part_keys(scope)
    updated = 0
    scope.find_each do |score|
      key = Score.derive_group_key(score.title, score.thumbnail_url)
      next if score.group_key == key

      score.update_column(:group_key, key)
      updated += 1
    end
    updated
  end

  def assign_bundle_keys(listings, split_keys, pending_keys)
    # Old bare keys must not support themselves or affect the pack test. As
    # before, existence includes deleted parts and keys from other sources.
    parts = Score.where(PART_TITLE_SQL)
    members = parts.or(Score.where("source IS NOT ?", "smd"))
    instrumental_packs = parts.active.where(source: "smd").where.not(group_key: nil).group(:group_key)
                              .having("COUNT(*) = COUNT(*) FILTER (WHERE smd_category = ?)", "Choir Instrumental Pak")
                              .pluck(:group_key).to_set

    updated = 0
    listings.find_each do |score|
      key = members.derive_bundle_group_key(score.title, score.thumbnail_url)
      if key && !score.deleted? && score.smd_category&.match?(/\bChoir\z/i) && instrumental_packs.include?(key)
        split_keys << key
        key = nil
      end
      unless key
        pending_keys[score.id] = score.group_key if score.group_key
        next
      end
      next if score.group_key == key

      score.update_column(:group_key, key)
      updated += 1
    end
    updated
  end

  # Complete-set listings (bare title, shared product code). Absorbed only as the
  # group's unique bare candidate with a category matching the group's parts —
  # a shared HL folio code alone also links distinct SKUs (choir vocal scores,
  # audio tracks) that must stay visible as their own cards.
  def assign_parent_keys(listings, split_keys, pending_keys)
    candidates = {}
    listings.active.find_each do |score|
      next if score.group_key && !pending_keys.key?(score.id) # confirmed bundle

      key = Score.derive_parent_group_key(score.title, score.thumbnail_url)
      next unless key && !split_keys.include?(key)

      # A second listing rules out the whole key, regardless of category.
      candidates[key] = candidates.key?(key) ? nil : [score.id, score.smd_category]
    end

    updated = 0
    candidates.each do |key, candidate|
      next unless candidate

      id, category = candidate
      next unless parent_category_matches_group?(category, key, pending_keys)

      previous = pending_keys.delete(id)
      next if previous == key

      updated += listings.active.where(id: id, group_key: previous).update_all(group_key: key)
    end
    updated
  end

  def parent_category_matches_group?(category, key, pending_keys)
    return false if category.blank? || category.match?(/audio/i)

    Score.active.where(group_key: key, smd_category: category).ids.any? { |id| !pending_keys.key?(id) }
  end

  # These unconfirmed keys used to be cleared in the part pass.
  def clear_stale_keys(listings, pending_keys)
    pending_keys.sum do |id, key|
      listings.where(id: id, group_key: key).update_all(group_key: nil)
    end
  end
end
