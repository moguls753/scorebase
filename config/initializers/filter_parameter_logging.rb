# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :saved_ids, :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  /\A(?:q|draft|refinement|comment|events|events_json|properties|landing_page|referrer|referring_domain|utm_\w+)\z/i
]

# Rails filters raw query keys and splits values at semicolons. Omit the query
# on search routes; the decoded, filtered parameter log still includes filters.
module SearchLogPath
  SEARCH_PATH = %r{\A(?:/+de)?(?:/+(?:scores|smart-search(?:/+(?:refine|feedback))?))?(?:\.[^/]+)?/*\z}

  def filtered_path
    return path if !query_string.empty? && SEARCH_PATH.match?(path_info)

    super
  end
end
ActionDispatch::Request.prepend(SearchLogPath)

# Legacy events have arbitrary top-level keys, including name and id. Silence these
# requests before the Rails request line, without filtering those keys site-wide.
Rails.application.config.middleware.insert_before Rails::Rack::Logger, Rails::Rack::SilenceRequest,
  path: %r{\A/+(?:_internal|ahoy)/+(?:events|visits)(?:\.[^/]+)?/*\z}
