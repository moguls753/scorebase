class ApplicationController < ActionController::Base
  include Ahoy::Controller

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  around_action :switch_locale

  private

  def switch_locale(&action)
    # The unprefixed URL is the default language, even with ?locale or a different browser preference.
    I18n.with_locale(request.path_parameters[:locale] || I18n.default_locale, &action)
  end

  def default_url_options
    { locale: I18n.locale == I18n.default_locale ? nil : I18n.locale }
  end

  # Used by non-Ahoy callers (e.g. ScoresController view-counter increment).
  # Ahoy itself does its own bot detection inside Ahoy::Tracker.
  def bot?
    ua = request.user_agent
    return true if ua.blank? || ua.length < 20
    RequestTraffic.explicit_automation?(ua) || DeviceDetector.new(ua).bot?
  end

  def prefetch?
    RequestTraffic.prefetch?(request.env)
  end

  def client_ip
    request.headers["CF-Connecting-IP"].presence || request.remote_ip
  end

  # Protect production site during testing phase
  # Remove this once ready to launch publicly
  # Set password via: rails credentials:edit
  # Add: basic_auth: { user: "admin", password: "your_password" }
  # http_basic_authenticate_with(
  #   name: Rails.application.credentials.dig(:basic_auth, :user) || "admin",
  #   password: Rails.application.credentials.dig(:basic_auth, :password),
  #   if: -> { Rails.env.production? && Rails.application.credentials.dig(:basic_auth, :password).present? }
  # )
end
