# Ahoy is wired through DailyStat: hourly AggregateDailyStatsJob rolls
# Ahoy data into DailyStat rows that the Avo dashboard reads. Ahoy data
# itself is pruned after AggregateDailyStatsJob::RETENTION_DAYS; DailyStat
# is the long-term aggregate.

class Ahoy::Store < Ahoy::DatabaseStore
  # device_detector returns ~13 device categories; the dashboard only knows
  # desktop / mobile / tablet. Bucket on the way in so historical rows and
  # new rows share the same key set.
  # Two vocabularies land here: Cloudflare's CF-Device-Type (mobile/tablet/desktop)
  # and device_detector's (smartphone/phablet/…). Missing "mobile" silently bucketed
  # every phone as desktop for months — the default hid it, so it is "unknown" now.
  DEVICE_BUCKETS = Hash.new("unknown").merge!(
    "desktop"        => "desktop",
    "mobile"         => "mobile",
    "smartphone"     => "mobile",
    "phablet"        => "mobile",
    "feature phone"  => "mobile",
    "feature_phone"  => "mobile",
    "tablet"         => "tablet"
  ).freeze

  HOSTNAME = /\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-z]{2,63}|xn--[a-z0-9-]{0,58}[a-z0-9])\z/

  def track_event(data)
    # DatabaseStore creates a visit on demand, so validate before calling super.
    properties = Ahoy::EventProperties.for(data[:name], data[:properties])
    return unless properties

    # Never create or adjust a visit for list activity, or attach a saved ID to it.
    if data[:name] == Ahoy::EventProperties::SAVED_SCORES
      date = data[:time].utc.to_date
      if properties[:action] == "add"
        SavedScoreAdd.increment_for(date, properties.fetch(:score_id))
        SavedScoreVisit.mark(date, visit.id) if visit
      else
        SavedListAction.increment_for(date, properties.fetch(:action))
      end
      return
    end

    @view_domain = normalize_domain(properties.delete(:referring_domain))
    event = { name: data[:name], time: data[:time], properties: properties }

    # DatabaseStore clamps events to the visit start. The landing view may
    # still be in flight, so keep the click time already checked by Tracker.
    earlier = visit && data[:time] < visit.started_at
    return visit.events.create!(event) if earlier && Ahoy::Event::CLICK_EVENTS.value?(data[:name])

    # Only a click or format switch can leave a visit awaiting its first view.
    # A direct first view also has a nil domain and must never be relabelled.
    add_source = @view_domain && visit && visit.referring_domain.nil? &&
      !visit.events.exists?(name: "$view") && visit.events.exists?

    # For a delayed view, move the cached start before DatabaseStore clamps it.
    earlier_view = earlier && data[:name] == "$view"
    visit.started_at = data[:time] if earlier_view

    super(event)
    visit.referring_domain = @view_domain if add_source
    visit.save! if earlier_view || add_source
  end

  def track_visit(data)
    # API params can supply landing URLs, UTM values, referrers and app metadata.
    data = data.slice(:visit_token, :visitor_token, :started_at, :user_agent, :browser, :os, :device_type)
    if (req = request)
      cf_country = req.headers["CF-IPCountry"]
      data[:country] = cf_country.upcase if cf_country&.match?(/\A(?:[a-zA-Z]{2}|T1)\z/)

      cf_device = req.headers["CF-Device-Type"]
      data[:device_type] = cf_device if cf_device.present?

      ip = req.headers["CF-Connecting-IP"].presence || req.remote_ip
      ua = req.user_agent.to_s
      today = Date.current
      data[:visitor_hash]      = VisitorHash.from(ip: ip, user_agent: ua, date: today)
      data[:visitor_hash_next] = VisitorHash.from_next(ip: ip, user_agent: ua, date: today)
    end

    data[:device_type] = bucket_device(data[:device_type])
    data[:referring_domain] = @view_domain
    super(data)
  end

  private

  def bucket_device(value)
    return nil if value.blank?
    DEVICE_BUCKETS[value.to_s.downcase]
  end

  # Also normalises www-prefixed domains so the dashboard doesn't split
  # `www.google.com` and `google.com` into separate rows.
  def normalize_domain(value)
    return nil unless value.is_a?(String) && value.ascii_only? && value.bytesize <= 253

    host = value.strip.downcase.delete_prefix("www.")
    host if host.match?(HOSTNAME)
  end
end

# Route only event POSTs; do not auto-mount the visits API.
Ahoy.api = false
Ahoy.server_side_visits = :when_needed

# No IP-based geocoding; we set country from Cloudflare's CF-IPCountry header in the Store.
Ahoy.geocode = false

Ahoy.cookies = :none

# The store also excludes the IP from the persisted visit.
Ahoy.mask_ips = true

# Skip tracking for admin pages, the Solid Queue dashboard, prefetch hits, and
# the score-file download endpoints (those are content access, not user
# behavior, and dominate the dashboard with bulk-harvest noise).
# Bot detection (device_detector) is handled separately inside Ahoy::Tracker.
Ahoy.exclude_method = lambda do |_controller, request|
  request.path.start_with?("/admin", "/jobs") || request.path.match?(%r{\A/(?:de/)?saved(?:/|\z)}) ||
    request.path.match?(%r{\A/(?:de/)?scores/\d+/file(?:/|\z)}) ||
    RequestTraffic.prefetch?(request.env) || RequestTraffic.explicit_automation?(request.user_agent)
end
