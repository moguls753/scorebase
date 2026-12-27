import { Controller } from "@hotwired/stimulus"

// Keep the redirect out of href so link scanners don't follow it.
export default class extends Controller {
  static values = { url: String, scoreId: Number, event: String, placement: String, pageScoreId: Number }

  go(event) {
    event.preventDefault()
    if (!this.hasUrlValue) return

    // Open synchronously before optional measurement; the redirect checks Referer.
    window.open(this.urlValue, "_blank", "noopener")

    if (event.isTrusted && this.hasScoreIdValue && this.hasEventValue) {
      this.dispatch("click", { detail: {
        name: this.eventValue,
        properties: {
          score_id: this.scoreIdValue,
          page_score_id: this.pageScoreIdValue,
          placement: this.placementValue
        }
      } })
    }
  }
}
