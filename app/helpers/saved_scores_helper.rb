module SavedScoresHelper
  def saved_format(score)
    format = Stretta::FormatPartner.format_for(score)
    t("score.stretta_format.#{format}") if format
  end

  def saved_label(score)
    category = score.smd_category
    if score.smd? && SmdChoralVoicings::CATEGORIES.include?(category)
      return translate_hub_name(:ensembles, name: category, slug: category.parameterize)
    end

    saved_format(score) || score.smd_category.presence || score.available_formats.map(&:upcase).join(", ").presence ||
      score.source.presence&.upcase || t("saved.edition")
  end

  def saved_description(score)
    [ score.composer, score.primary_instrument, score.brand, saved_part(score) ].compact_blank.uniq.join(" · ")
  end

  def saved_part(score)
    score.stretta_metadata["itemtype"] if score.stretta? && score.stretta_metadata.is_a?(Hash)
  end

  def saved_price(score)
    return unless score.commercial?
    return t("saved.unavailable") unless score.recommendable_purchase_target?

    order = order_pricing(score)
    if (minimum = minimum_order(score, order: order))
      quantity = t("score.min_quantity_only", count: minimum[:quantity])
      total = t("score.order_total", total: minimum[:total]) if minimum[:total]
      [ quantity, total ].compact.join(", ")
    else
      format_price(order.unit_price, score.price_currency)
    end
  end
end
