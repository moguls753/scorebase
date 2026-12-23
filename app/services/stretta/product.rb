# frozen_string_literal: true

# The one shape Classifier, Grouping and ProductMapper consume. Built here so a
# response-format change lands in a single place.
#
# custom.texts carries the fields that matter: the product `title` is truncated to
# a fixed length by the shop ("…so ist a" vs "…so ist au" for the same work), so
# the work title is read from texts.title and never from the product title.
module Stretta
  class Product
    ROLE_KEYS = %i[role name slug bio].freeze
    SEARCH_FIELDS = %i[description content preview_pdfs].freeze
    TEXT_FIELDS = %w[title subtitle itemtype instrument description content].freeze
    METAFIELDS = { order_no: "orderNo", difficulty: "difficulty", ismn: "ismn", isbn: "isbn", minquantity: "minQuantity" }.freeze
    REFRESH_FIELDS = (TEXT_FIELDS.map(&:to_sym) + METAFIELDS.keys + %i[authors vendor product_type preview_pdfs bulk_prices]).freeze

    def self.from_graphql(node, verify_metadata: false)
      texts = metadata_value(node, "texts", Hash, verify_metadata) || {}
      previews = metadata_value(node, "previewPdfs", Array, verify_metadata)
      if verify_metadata && Array(previews).any? { |ref| !ref.is_a?(String) }
        raise Client::Error, "invalid publisher metadata"
      end
      preview_pdfs = Array(previews).grep(String).compact_blank

      publisher_fields(node, texts, verify_metadata).merge(
        handle: node["handle"],
        product_title: node["title"],
        available_for_sale: node["availableForSale"] == true,
        created_at: node["createdAt"],
        image_url: node.dig("featuredImage", "url"),
        price: node.dig("priceRange", "minVariantPrice", "amount")&.to_f,
        compare_at_price: node.dig("compareAtPriceRange", "minVariantPrice", "amount")&.to_f,

        languages: texts["languages"],
        pages: parse_json(value(node, "pages")),
        slugs: parse_json(value(node, "slugs")),
        facets: parse_json(value(node, "facets")),
        preview_pdfs: preview_pdfs,
        preview_pdf: preview_pdfs.any?
      ).tap { |product| product[:slug_de] = product[:slugs]&.dig("DE") }
    end

    # GraphQL returns texts as a single JSON value, not a patch. Missing keys
    # inside it must clear the old edition's notes, scoring and credits.
    def self.publisher_fields(node, texts, verify)
      fields = TEXT_FIELDS.index_with { |key| texts[key] }.symbolize_keys
      fields[:vendor] = node["vendor"] if node.key?("vendor")
      fields[:product_type] = node["productType"] if node.key?("productType")
      METAFIELDS.each do |key, name|
        fields[key] = value(node, name, verify) if node.key?(name)
      end
      raise Client::Error, "invalid publisher metadata" if verify && !fields.values.compact.all?(String)

      fields[:bulk_prices] = metadata_value(node, "bulkPrices", Array, verify) if node.key?("bulkPrices")
      fields[:authors] = authors(texts["authors"], verify)
      fields
    end
    private_class_method :publisher_fields

    def self.authors(list, verify = false)
      if verify && !list.nil? && !(list.is_a?(Array) && list.all?(Hash))
        raise Client::Error, "invalid authors"
      end

      Array(list).filter_map do |author|
        next unless author.is_a?(Hash)
        if verify && !author.values_at("role", "name", "slug").compact.all?(String)
          raise Client::Error, "invalid author"
        end

        author.symbolize_keys.slice(*ROLE_KEYS)
      end
    end

    def self.value(node, key, verify = false)
      field = node[key]
      return if field.nil?
      return field["value"] if field.is_a?(Hash) && field["value"].is_a?(String)

      raise Client::Error, "invalid #{key} metafield" if verify
    end

    def self.metadata_value(node, key, type, verify)
      field = node[key]
      return if key == "bulkPrices" && field.is_a?(Hash) && field["value"] == ""

      parsed = parse_json(field["value"]) if field.is_a?(Hash) && field["value"].is_a?(String)
      if verify && (!node.key?(key) || (!field.nil? && !parsed.is_a?(type)))
        raise Client::Error, "invalid #{key} metafield"
      end
      parsed if parsed.is_a?(type)
    end
    private_class_method :metadata_value

    def self.parse_json(raw)
      return nil if raw.blank?

      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end
  end
end
