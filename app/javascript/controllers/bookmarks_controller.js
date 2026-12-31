import { Controller } from "@hotwired/stimulus"
import { readSaved, writeSaved } from "saved_scores"

export default class extends Controller {
  static targets = ["button", "count", "notice", "partner"]
  static values = { hint: String, error: String }

  connect() {
    this.refresh()
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  // Search results can be replaced inside a Turbo frame without replacing the body.
  buttonTargetConnected(button) {
    if (this.ids) this.updateButton(button)
  }

  partnerTargetConnected(label) {
    if (this.ids) label.hidden = !this.ids.has(Number(label.dataset.id))
  }

  refresh() {
    try {
      this.ids = new Set(readSaved())
    } catch {
      this.ids = null
    }
    for (const count of this.countTargets) count.textContent = this.ids?.size || ""
    this.buttonTargets.forEach(button => this.updateButton(button))
    this.partnerTargets.forEach(label => label.hidden = !this.ids?.has(Number(label.dataset.id)))
  }

  updateButton(button) {
    button.hidden = false
    button.setAttribute("aria-pressed", String(this.ids?.has(Number(button.dataset.id)) || false))
  }

  toggle({ currentTarget }) {
    try {
      const ids = new Set(readSaved())
      const id = Number(currentTarget.dataset.id)
      const first = !ids.size
      if (!ids.delete(id)) ids.add(id)
      writeSaved([...ids])
      this.refresh()
      if (first) this.notify(this.hintValue)
      else this.clear()
    } catch {
      this.notify(this.errorValue)
    }
  }

  notify(message) {
    this.clear()
    this.noticeTarget.textContent = message
    this.timer = setTimeout(() => this.clear(), 5500)
  }

  clear() {
    clearTimeout(this.timer)
    this.noticeTarget.textContent = ""
  }
}
