source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use sqlite3 as the database for Active Record
gem "sqlite3", ">= 2.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", "~> 7.2"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Error tracking + performance monitoring, self-hosted via GlitchTip [https://glitchtip.com]
gem "sentry-ruby"
gem "sentry-rails"

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.0", ">= 2.0.3"

# S3-compatible storage (Cloudflare R2) for thumbnail CDN
gem "aws-sdk-s3", require: false

# Use Tailwind CSS [https://github.com/rails/tailwindcss-rails]
gem "tailwindcss-rails"

# Admin interface [https://avohq.io]
gem "avo", ">= 3.32.1", "< 4"

# Job queue dashboard for Solid Queue [https://github.com/rails/mission_control-jobs]
gem "mission_control-jobs"

# Lucide Icons [https://github.com/lucide-icons/lucide]
gem "lucide-rails"

# Pagination [https://github.com/kaminari/kaminari]
gem "kaminari"

# SEO: Sitemap generation [https://github.com/kjvarga/sitemap_generator]
gem "sitemap_generator"

# CSV parsing (required in Ruby 3.4+)
gem "csv"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"
  gem "pry-rails"

  # Annotate models with schema info [https://github.com/drwl/annotaterb]
  gem "annotaterb"

  # Preview emails in browser instead of sending them
  gem "letter_opener"
end

gem "rspec-rails", group: [:development, :test]

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver"

  # RSpec testing framework
  gem "webmock"  # Mock HTTP requests

  # Test data generation
  gem "factory_bot_rails"
  gem "faker"

  # Better matchers for Rails testing
  gem "shoulda-matchers"

  # Code coverage
  gem "simplecov", require: false

  # JUnit XML formatter for CI
  gem "rspec_junit_formatter"
end

# Charts
gem "chartkick"

# Server-side analytics (replaces hand-rolled DailyStat tracking)
# device_detector is Ahoy's bot-detection + browser/device parsing backend
gem "ahoy_matey"
gem "device_detector"
