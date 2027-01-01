import { Application } from "@hotwired/stimulus"

const application = Application.start()

// Configure Stimulus development experience
application.debug = false
window.Stimulus   = application

// Observe Turbo before controllers load asynchronously. Only a same-URL replacement is a refresh.
let turboRefresh
document.addEventListener("turbo:visit", ({ detail: { action, url } }) => {
  turboRefresh = action === "replace" && url === document.baseURI
})

// Browser navigation timing describes the initial document, not later Turbo visits.
export function isPageRefresh() {
  if (turboRefresh !== undefined) return turboRefresh
  try {
    return performance.getEntriesByType("navigation")[0]?.type === "reload"
  } catch {
    return false
  }
}

export { application }
