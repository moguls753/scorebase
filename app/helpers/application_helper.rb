module ApplicationHelper
  def language_prefix(locale)
    root_path(locale: locale == I18n.default_locale ? nil : locale).chomp("/")
  end

  # The root and /scores share a controller action, not a canonical path.
  def localized_path(locale)
    path = request.path.delete_prefix(language_prefix(I18n.locale)).sub(%r{\A[\\/]+}, "")
    prefix = language_prefix(locale)
    path.empty? ? (prefix.presence || "/") : "#{prefix}/#{path}"
  end

  # A key signature belongs on a scores search, for example, not on a hub or detail page.
  def language_query_keys
    filters = case [controller_name, action_name]
    in ["scores", "index"] then ScoresController::SEARCH_TRIGGER_PARAMS
    in ["hub_pages", "composer" | "artist"] then HubPagesHelper::COMPOSER_FILTER_PARAMS
    in ["hub_pages", "genre" | "ensemble"] then HubPagesHelper::GENRE_FILTER_PARAMS
    in ["hub_pages", "period"] then HubPagesHelper::PERIOD_FILTER_PARAMS
    in ["hub_pages", "instrument" | "instrument_difficulty"] then HubPagesHelper::INSTRUMENT_FILTER_PARAMS
    in ["hub_pages", "christmas_choir" | "christmas_instrument"] then []
    in ["hub_pages", "christmas" | "composer_instrument" | "genre_instrument" | "period_instrument"]
      return %w[sort page]
    else
      return []
    end
    filters.map(&:to_s) + %w[q sort page]
  end

  def language_switch_path(locale)
    if controller_name == "smart_search"
      return smart_search_path(locale: locale == I18n.default_locale ? nil : locale, draft: @query.presence)
    end

    path = localized_path(locale)
    query = request.query_parameters.slice(*language_query_keys).select do |key, value|
      values = key == "language" && value.is_a?(Array) ? value : [value]
      values.any? && values.all? { |item| item.is_a?(String) && item.present? }
    end
    if query["language"].is_a?(String)
      # Rails can replace a preceding array or hash with a trailing scalar.
      pairs = ActionDispatch::QueryParser.each_pair(request.query_string)
      query.delete("language") if pairs.any? { |key, _| key.start_with?("language[") }
    end
    query.any? ? "#{path}?#{query.to_query}" : path
  end

  # Sanitize URL to prevent javascript: XSS attacks
  # Returns nil for unsafe URLs, allowing link_to to handle gracefully
  def safe_external_url(url)
    return nil if url.blank?

    uri = URI.parse(url.to_s.strip)
    uri.scheme&.match?(/\Ahttps?\z/i) ? url : nil
  rescue URI::InvalidURIError
    nil
  end

  # Check if the current user is authenticated as admin (via Avo)
  def admin_signed_in?
    session[:admin_authenticated] == true
  end

  # Generate Avo admin edit path for a record
  def avo_edit_path(record)
    resource_name = record.class.name.underscore.pluralize
    "/admin/resources/#{resource_name}/#{record.id}/edit"
  end
end
