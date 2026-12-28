# frozen_string_literal: true

module LlmScoreResponse
  # Prompts number scores from 1. Match only that number or its exact decimal
  # string, and reject duplicates before considering the payload of either row.
  def self.in_prompt_order(results, count)
    by_id = results.grep(Hash).group_by do |row|
      id = row["id"]
      id.to_s if id.is_a?(Integer) || id.is_a?(String)
    end

    (1..count).map do |id|
      rows = by_id[id.to_s]
      rows.first if rows&.one?
    end
  end

  def self.text_or_null?(row, key, optional: false)
    return false unless row.is_a?(Hash)
    return optional unless row.key?(key)

    value = row[key]
    value.nil? || (value.is_a?(String) && value.present?)
  end
end
