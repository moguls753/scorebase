# frozen_string_literal: true

module Stretta
  class FormatPartner
    FORMATS = { "physical" => "print", "dl_marcreift" => "download" }.freeze
    EDITION_FIELDS = %w[vendor order_no instrument itemtype].freeze
    Result = Data.define(:format, :alternative_format, :alternative)

    class << self
      include OrderPricing
      private :order_pricing

      def for(score)
        format = format_for(score)
        return unless format && score.available_for_sale? && !score.deleted? && !score.duplicate_of_id

        other = format == "print" ? "download" : "print"
        Result.new(format, other, alternative(score, other))
      end

      private

      def format_for(score)
        return unless score.stretta? && score.stretta_metadata.is_a?(Hash)

        FORMATS[score.stretta_metadata["product_type"]]
      end

      def alternative(score, other)
        return unless score.group_key&.start_with?(Grouping::PREFIX)

        edition = score.stretta_metadata.values_at(*EDITION_FIELDS)
        return unless edition.all? { |value| value.is_a?(String) && value.present? }
        return unless score.stretta_metadata["order_no"].match?(/\d/) && valid_target?(score)

        product = grouped_product(score)
        return unless product

        other_key = Grouping.key(product.merge(product_type: FORMATS.key(other)))
        # Probe both keys together. Without statistics SQLite can otherwise scan the entire source.
        members = Score.where(group_key: [score.group_key, other_key]).select(:id)
        rows = Score.active.not_duplicate.where(source: "stretta", available_for_sale: true, id: members)
                    .select(:id, :source, :external_id, :partner_slug, :title, :brand, :group_key, :stretta_metadata,
                            :price_eur, :available_for_sale, :deleted_at, :duplicate_of_id)
        matches = rows.select do |row|
          format_for(row) && row.stretta_metadata.values_at(*EDITION_FIELDS) == edition
        end
        current, alternatives = matches.partition { |row| row.group_key == score.group_key }
        return unless current == [score] && alternatives.one?

        identity = edition_identity(product)
        matches.each do |row|
          candidate = grouped_product(row)
          return unless candidate && edition_identity(candidate) == identity && valid_target?(row)
        end

        # Compare both slugs from the same query: a refresh can change the page's slug.
        partner = alternatives.first
        partner if partner.partner_slug != current.first.partner_slug
      end

      def valid_target?(score)
        order = order_pricing(score)
        order.quantity && order.unit_price && score.recommendable_purchase_target?
      end

      # Refresh can change publisher metadata without rebuilding the group key.
      def grouped_product(score)
        metadata = score.stretta_metadata
        return unless metadata["raw_title"].is_a?(String) && metadata["raw_title"].strip == score.title
        return unless metadata["vendor"] == score.brand
        return unless metadata["subtitle"].nil? || metadata["subtitle"].is_a?(String)

        product = metadata.slice("vendor", "order_no", "instrument", "product_type", "subtitle", "authors").deep_symbolize_keys
        product[:title] = metadata["raw_title"]
        authors = product.fetch(:authors, [])
        return unless authors.is_a?(Array) && authors.all? { |author| valid_author?(author) }

        product if Grouping.key(product) == score.group_key
      end

      # Grouping drops accidentals and roles. Ignore only title case, whitespace and credit order.
      def edition_identity(product)
        credits = product.fetch(:authors, []).map { |author| author.values_at(:role, :name, :slug) }.tally
        [product[:title].squish.downcase, product[:subtitle].to_s.squish.downcase, credits]
      end

      def valid_author?(author)
        author.is_a?(Hash) && author.values_at(:role, :name, :slug).compact.all?(String) &&
          (author[:slug].present? || author[:name].present?)
      end
    end
  end
end
