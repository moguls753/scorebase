# frozen_string_literal: true

module Stretta
  module OrderPricing
    # Each threshold sets the price for every copy, starting at that quantity.
    def order_unit_price(score, tiers: bulk_prices(score))
      quantity = minimum_quantity(score)
      return score.display_price unless quantity

      threshold = tiers.keys.reverse_each.find { |amount| amount <= quantity }
      tiers.fetch(threshold, score.display_price)
    end

    def bulk_prices(score)
      tiers = stretta_order_metadata(score)&.dig("bulk_prices")
      return {} unless tiers.is_a?(Array)

      prices = Hash.new { |hash, amount| hash[amount] = Set.new }
      tiers.each do |tier|
        next unless tier.is_a?(Hash)

        amount = order_quantity(tier["amount"])
        value = tier["price"].to_s
        next unless amount && value.match?(/\A\d+(?:\.\d+)?\z/)

        # Round per copy before comparing duplicate prices or multiplying.
        price = BigDecimal(value).round(2)
        prices[amount] << price if price.positive? && price.to_f.finite?
      end

      # Keep a conflicting threshold as nil: it still supersedes lower prices.
      prices.sort.to_h { |amount, values| [amount, values.one? ? values.first : nil] }
    end

    private

    def stretta_order_metadata(score)
      score.stretta_metadata if score.stretta? && score.stretta_metadata.is_a?(Hash)
    end

    def order_quantity(value)
      return unless value.to_s.match?(/\A\d+(?:\.0+)?\z/)

      quantity = value.to_i
      quantity if quantity.positive?
    end

    def minimum_quantity(score)
      return unless score.display_price&.positive?

      quantity = order_quantity(stretta_order_metadata(score)&.dig("minquantity"))
      quantity if quantity && quantity > 1
    end
  end
end
