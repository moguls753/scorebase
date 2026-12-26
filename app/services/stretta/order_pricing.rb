# frozen_string_literal: true

module Stretta
  module OrderPricing
    Order = Data.define(:quantity, :unit_price, :maximum, :tiers) do
      # A base price can still be displayed when the minimum is invalid, but it isn't an order quote.
      def quotable?
        !quantity.nil? && !unit_price.nil?
      end

      # A single copy is an order too, but not a minimum to advertise.
      def minimum
        quantity if quantity && quantity > 1
      end

      def minimum_hint_price
        unit_price unless maximum && conflicting_tiers?
      end

      def price_rows
        return [] unless unit_price
        return tiers.to_a unless conflicting_tiers?

        # A gap makes open-ended labels misleading. Start at the actual order and
        # keep even unknown prices as boundaries for the preceding range.
        amounts = [quantity] + tiers.keys.select { |amount| amount > quantity }
        amounts.each_with_index.filter_map do |amount, index|
          price = tiers.fetch(amount, unit_price)
          [amount, price, amounts[index + 1]&.pred] if price
        end
      end

      private

      def conflicting_tiers? = tiers.value?(nil)
    end

    def order_pricing(score)
      base = order_base_price(score)
      return Order.new(nil, nil, nil, {}) unless base

      metadata = score.stretta_metadata if score.stretta? && score.stretta_metadata.is_a?(Hash)
      minimum = metadata&.dig("minquantity")
      quantity = minimum.nil? ? 1 : order_quantity(minimum)
      tiers = bulk_prices(metadata&.dig("bulk_prices"))
      # An invalid minimum leaves the applicable tier unknown, even if a tier starts at one.
      return Order.new(nil, tiers.empty? ? base : nil, nil, {}) unless quantity


      applicable, later = tiers.keys.partition { |amount| amount <= quantity }
      Order.new(quantity, tiers.fetch(applicable.last, base), later.first&.pred, tiers)
    end

    private

    def order_base_price(score)
      price = score.display_price
      price if price&.positive? && price.finite?
    end

    def bulk_prices(tiers)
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

    def order_quantity(value)
      return unless value.to_s.match?(/\A\d+(?:\.0+)?\z/)

      quantity = value.to_i
      quantity if quantity.positive?
    end
  end
end
