import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["menu", "hamburger"]

  open() {
    this.menuTarget.showModal()
    this.hamburgerTarget.setAttribute("aria-expanded", "true")
  }

  close() {
    if (!this.menuTarget.open) return
    this.menuTarget.querySelectorAll("details[open]").forEach(details => { details.open = false })
    this.menuTarget.close()
    this.hamburgerTarget.setAttribute("aria-expanded", "false")
    this.hamburgerTarget.focus({ preventScroll: true })
  }

  closeOnBackdrop(event) {
    if (event.target === this.menuTarget) this.close()
  }

  closeIfDesktop() {
    if (this.menuTarget.open && !this.hamburgerTarget.getClientRects().length) this.close()
  }
}
