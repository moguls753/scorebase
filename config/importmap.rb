# Pin npm packages by running ./bin/importmap

pin "application"
pin "analytics"
pin "saved_scores"
# uqr 0.1.3, dist/index.mjs (MIT). Encode the selection locally, never via a QR service.
pin "uqr", preload: false
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
