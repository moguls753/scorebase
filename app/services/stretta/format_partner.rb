# frozen_string_literal: true

module Stretta
  class FormatPartner
    FORMATS = { "physical" => "print", "dl_marcreift" => "download" }.freeze
    EDITION_FIELDS = %w[vendor order_no instrument itemtype].freeze
    Result = Data.define(:format, :alternative_format, :alternative)

    class << self
      include OrderPricing
      private :bulk_prices, :order_unit_price

      def for(score)
        format = format_for(score)
        return unless format && score.available_for_sale? && !score.deleted? && !score.duplicate_of_id

        other = format == "print" ? "download" : "print"
        Result.new(format, other, alternative(score, format, other))
      end

      private

      def format_for(score)
        return unless score.stretta? && score.stretta_metadata.is_a?(Hash)

        FORMATS[score.stretta_metadata["product_type"]]
      end

      def alternative(score, format, other)
        return unless score.group_key&.start_with?(Grouping::PREFIX)

        fields = score.group_key.split("|", -1)
        return unless fields.size == 7 && fields[-2] == format

        edition = score.stretta_metadata.values_at(*EDITION_FIELDS)
        return unless edition.all? { |value| value.is_a?(String) && value.present? }
        return unless score.stretta_metadata["order_no"].match?(/\d/) && valid_target?(score)

        fields[-2] = other
        # Probe both keys together. Without statistics SQLite can otherwise scan the entire source.
        members = Score.where(group_key: [score.group_key, fields.join("|")]).select(:id)
        rows = Score.active.not_duplicate.where(source: "stretta", available_for_sale: true, id: members)
                    .select(:id, :source, :external_id, :partner_slug, :title, :brand, :group_key, :stretta_metadata,
                            :price_eur, :available_for_sale, :deleted_at, :duplicate_of_id)
        matches = rows.select do |row|
          format_for(row) && row.stretta_metadata.values_at(*EDITION_FIELDS) == edition
        end
        current, alternatives = matches.partition { |row| row.group_key == score.group_key }
        return unless current == [score] && alternatives.one?
        return unless matches.all? { |row| valid_target?(row) && current_group?(row) }

        # Compare both slugs from the same query: a refresh can change the page's slug.
        partner = alternatives.first
        partner if partner.partner_slug != current.first.partner_slug
      end

      def valid_target?(score)
        minimum = score.stretta_metadata["minquantity"]
        return false unless minimum.nil? || order_quantity(minimum)

        price = order_unit_price(score)
        price&.positive? && price.finite? && RedirectsController::NUMERIC_ID.match?(score.external_id) &&
          valid_product_slug?(score.partner_slug, score.external_id)
      end

      def valid_product_slug?(slug, external_id)
        return false unless RedirectsController::SAFE_SLUG.match?(slug)
        return false if slug.match?(/\A(?:x-nr-|nr-)?\d+\z/)

        # A title can contain its own -nr-<number> before the final product ID.
        suffix = slug[/-nr-(\d+)\z/, 1]
        suffix.nil? || suffix == external_id
      end

      # Refresh can change publisher metadata without rebuilding the group key.
      def current_group?(score)
        metadata = score.stretta_metadata
        return false unless metadata["raw_title"].is_a?(String) && metadata["raw_title"].strip == score.title
        return false unless metadata["vendor"] == score.brand
        return false unless metadata["subtitle"].nil? || metadata["subtitle"].is_a?(String)

        product = metadata.slice("vendor", "order_no", "instrument", "product_type", "subtitle", "authors").deep_symbolize_keys
        authors = product.fetch(:authors, [])
        return false unless authors.is_a?(Array) && authors.all? { |author| valid_author?(author) }

        Grouping.key(product.merge(title: metadata["raw_title"])) == score.group_key
      end

      def valid_author?(author)
        author.is_a?(Hash) && author.values_at(:slug, :name).compact.all?(String) &&
          (author[:slug].present? || author[:name].present?)
      end
    end
  end
end
