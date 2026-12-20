class BackfillGroupKeysJob < ApplicationJob
  queue_as :default

  # Idempotent, so a transient SQLite lock can safely retry from scratch
  retry_on ActiveRecord::StatementInvalid, wait: :polynomially_longer, attempts: 3

  def perform
    scope = Score.where(source: "smd").select(:id, :title, :thumbnail_url, :group_key, :smd_category, :deleted_at)
    split_keys = Set.new

    stats = {
      part_keys: assign_part_keys(scope),
      bundle_keys: assign_bundle_keys(scope, split_keys),
      parent_keys: assign_parent_keys(scope, split_keys),
      representatives: assign_representatives(split_keys: split_keys)
    }
    logger.info "[BackfillGroupKeys] #{stats}"
    stats
  end

  # A regroup import has no SMD split keys. It must not re-elect or demote SMD rows.
  def assign_stretta_representatives
    assign_representatives(split_keys: [], source: "stretta")
  end

  private

  # One atomic UPDATE for promotions and demotions. CASE maps missing winners
  # to NULL; IS NOT compares the actual flag (including false) and avoids firing
  # both FTS triggers on unchanged rows under a database-wide lock.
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

  # After pass 1 only parts carry keys. Check them before any bundle joins:
  # even one unknown or non-pack category makes a shared folio inconclusive.
  def assign_bundle_keys(scope, split_keys)
    instrumental_packs = scope.active.where.not(group_key: nil).group(:group_key)
                              .having("COUNT(*) = COUNT(*) FILTER (WHERE smd_category = ?)", "Choir Instrumental Pak")
                              .pluck(:group_key).to_set

    updated = 0
    scope.where(group_key: nil).find_each do |score|
      key = Score.derive_bundle_group_key(score.title, score.thumbnail_url)
      next unless key
      if !score.deleted? && score.smd_category&.match?(/\bChoir\z/i) && instrumental_packs.include?(key)
        split_keys << key
        next
      end

      score.update_column(:group_key, key)
      updated += 1
    end
    updated
  end

  # Complete-set listings (bare title, shared product code). Absorbed only as the
  # group's unique bare candidate with a category matching the group's parts —
  # a shared HL folio code alone also links distinct SKUs (choir vocal scores,
  # audio tracks) that must stay visible as their own cards.
  def assign_parent_keys(scope, split_keys)
    candidates = Hash.new { |hash, key| hash[key] = [] }
    scope.active.where(group_key: nil).where("title NOT LIKE '% - %'").find_each do |score|
      key = Score.derive_parent_group_key(score.title, score.thumbnail_url)
      candidates[key] << score if key && !split_keys.include?(key)
    end

    updated = 0
    candidates.each do |key, scores|
      next unless scores.one?

      parent = scores.first
      next unless parent_category_matches_group?(parent, key)

      parent.update_column(:group_key, key)
      updated += 1
    end
    updated
  end

  def parent_category_matches_group?(parent, key)
    category = parent.smd_category
    return false if category.blank? || category.match?(/audio/i)

    Score.active.where(group_key: key).where.not(id: parent.id)
         .distinct.pluck(:smd_category).include?(category)
  end
end
