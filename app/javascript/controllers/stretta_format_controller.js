import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { direction: String }

  track() {
    window.ahoy?.track("Stretta format switch", { direction: this.directionValue })
  }
}
