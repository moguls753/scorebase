import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { direction: String }

  track(event) {
    if (event.isTrusted) this.dispatch("switch", { detail: { direction: this.directionValue } })
  }
}
