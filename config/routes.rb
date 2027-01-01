Rails.application.routes.draw do
  mount_avo

  # Affiliate redirects with click tracking
  get "/go/smd/:smd_id", to: "redirects#smd", as: :smd_redirect
  get "/go/stretta/:id", to: "redirects#stretta", as: :stretta_redirect

  # Job queue dashboard (same auth as Avo admin)
  mount MissionControl::Jobs::Engine, at: "/jobs"

  %w[/_internal /ahoy].each do |prefix|
    post "#{prefix}/events", to: "ahoy_events#create"
    # No visits API. A fixed 404 avoids logging caller-supplied formats in routing errors.
    post "#{prefix}/visits", to: ->(_env) { [404, {}, []] }
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Redirect /en/* to /* (English is default, no prefix needed)
  # %2F decodes to a leading slash, which would make the target protocol-relative (open redirect).
  get "/en/*path", to: redirect(status: 301) { |params, _req|
    "/#{ActionDispatch::Journey::Router::Utils.escape_path(params[:path].to_s.sub(%r{\A[\\/]+}, ''))}"
  }
  get "/en", to: redirect("/", status: 301)

  prefixed_locales = I18n.available_locales - [I18n.default_locale]
  scope "(:locale)", locale: Regexp.union(prefixed_locales.map(&:to_s)) do
    # Smart Search BETA — canonical URL for the tool
    get "smart-search", to: "smart_search#show", as: :smart_search
    post "smart-search/feedback", to: "smart_search#feedback", as: :feedback_smart_search
    post "smart-search/refine", to: "smart_search#refine", as: :refine_smart_search

    # Pricing / Pro landing page
    get "pro", to: "pages#pro", as: :pro_landing
    post "waitlist", to: "waitlist_signups#create", as: :waitlist_signup

    # Old tool URL — 301 redirect for any external bookmarks
    get "search/ai", to: redirect { |params, _req|
      params[:locale] ? "/#{params[:locale]}/smart-search" : "/smart-search"
    }, status: 301

    # Scores
    get "saved", to: "saved_scores#index", as: :saved_scores
    post "saved/editions", to: "saved_scores#editions", as: :saved_editions

    resources :scores, only: [:index, :show] do
      member do
        get "file/:file_type", to: "scores#serve_file", as: "file"
      end
    end

    # Hub/Landing Pages (SEO vanity pages)
    # Single dimension
    get "composers", to: "hub_pages#composers_index", as: :composers
    get "composers/:slug", to: "hub_pages#composer", as: :composer
    get "artists", to: "hub_pages#artists_index", as: :artists
    get "artists/:slug", to: "hub_pages#artist", as: :artist
    get "genres", to: "hub_pages#genres_index", as: :genres
    get "genres/:slug", to: "hub_pages#genre", as: :genre
    get "instruments", to: "hub_pages#instruments_index", as: :instruments
    get "instruments/:slug", to: "hub_pages#instrument", as: :instrument
    get "periods", to: "hub_pages#periods_index", as: :periods
    get "periods/:slug", to: "hub_pages#period", as: :period
    get "ensembles", to: "hub_pages#ensembles_index", as: :ensembles
    get "ensembles/:slug", to: "hub_pages#ensemble", as: :ensemble

    # Combined pages (Tier 1 combinations)
    get "composers/:composer_slug/:instrument_slug", to: "hub_pages#composer_instrument", as: :composer_instrument
    get "genres/:genre_slug/:instrument_slug", to: "hub_pages#genre_instrument", as: :genre_instrument
    get "periods/:period_slug/:instrument_slug", to: "hub_pages#period_instrument", as: :period_instrument

    # Instrument + Difficulty pages (SEO landing pages like /piano/beginners)
    # Short URLs for better SEO - matches only valid instruments and difficulty levels
    get ":instrument_slug/:difficulty_slug", to: "hub_pages#instrument_difficulty", as: :instrument_difficulty,
        constraints: {
          instrument_slug: /piano|organ|harpsichord|clavichord|celesta|harmonium|accordion|keyboard|synthesizer|violin|viola|cello|double-bass|fiddle|guitar|harp|lute|theorbo|mandolin|banjo|ukulele|flute|piccolo|recorder|oboe|english-horn|clarinet|basset-horn|bassoon|contrabassoon|saxophone|trumpet|cornet|flugelhorn|horn|trombone|tuba|euphonium|timpani|xylophone|marimba|vibraphone|glockenspiel|percussion|drums|voice/,
          difficulty_slug: /beginner|elementary|intermediate|advanced|expert/
        }

    # Seasonal landing pages (Christmas)
    # NOTE: instrument_slug constraint must match HubDataBuilder::CHRISTMAS_INSTRUMENTS
    get "christmas", to: "hub_pages#christmas", as: :christmas
    get "christmas/choir", to: "hub_pages#christmas_choir", as: :christmas_choir
    get "christmas/:instrument_slug", to: "hub_pages#christmas_instrument", as: :christmas_instrument,
        constraints: { instrument_slug: /piano|violin|viola|cello|guitar|flute|clarinet|saxophone|trumpet|horn|trombone|tuba|organ/ }

    # Pages
    get "about", to: "pages#about"
    get "impressum", to: "pages#impressum"

    # Root path
    root "scores#index"
  end
end

if defined? ::Avo
  Avo::Engine.routes.draw do
    # These routes are protected by Avo's authentication
    get "rag_pipeline", to: "tools#rag_pipeline", as: :rag_pipeline
    get "affiliate_stats", to: "tools#affiliate_stats", as: :affiliate_stats
    get "saved_score_stats", to: "tools#saved_score_stats", as: :saved_score_stats
    get "analytics", to: "tools#analytics", as: :analytics
  end
end
