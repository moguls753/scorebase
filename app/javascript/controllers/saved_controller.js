import { Controller } from "@hotwired/stimulus"
import { isPageRefresh } from "controllers/application"
import { parseSnapshot, readSaved, snapshot, writeSaved } from "saved_scores"

export default class extends Controller {
  static targets = ["items", "empty", "undo", "message", "menu", "export", "file", "link", "download",
    "qrButton", "copyButton", "code", "preview", "incoming", "heading", "limit", "retry"]
  static values = { url: String, error: String, invalid: String, loadError: String,
    copied: String, duplicate: String, long: String }

  connect() {
    this.fragment()
  }

  disconnect() {
    this.request?.abort()
  }

  async fragment(event) {
    const text = location.hash.slice(1)
    if (text) return this.preview(text.length <= 2000 ? text : "")
    if (history.state?.savedPreview) return this.preview(history.state.savedPreview)
    this.pending = []
    const opening = !event && !isPageRefresh()
    const loaded = await this.refresh()
    if (!opening || !loaded || !this.element.isConnected || document.documentElement.hasAttribute("data-turbo-preview")) return

    // The optional analytics module may load before or after this controller.
    if (!this.element.dataset.savedOpen) {
      this.element.dataset.savedOpen = "ready"
      this.dispatch("open")
    }
  }

  async file({ currentTarget }) {
    const file = currentTarget.files[0]
    if (!file) return
    currentTarget.value = ""
    const text = file.size <= 1_000_000 ? (await file.text().catch(() => "")).trim() : ""
    if (!this.element.isConnected) return
    this.rememberPreview(text)
    this.preview(text)
  }

  importList() {
    this.fileTarget.click()
  }

  toggleMenu() {
    this.exportTarget.hidden = !this.exportTarget.hidden
    this.menuTarget.ariaExpanded = String(!this.exportTarget.hidden)
  }

  closeMenu() {
    this.exportTarget.hidden = true
    this.menuTarget.ariaExpanded = "false"
  }

  preview(text) {
    this.closeMenu()
    try {
      this.pending = parseSnapshot(text)
    } catch {
      this.pending = []
    }
    // Turbo replaces history.state on reload. Retain the incoming fragment until a decision.
    const invalid = this.pending.length === 0
    if (invalid) this.rememberPreview(null)
    this.refresh()
    if (invalid) this.messageTarget.textContent = this.invalidValue
  }

  rememberPreview(savedPreview) {
    history.replaceState({ ...history.state, savedPreview }, "", location.pathname + location.search)
  }

  cancel() {
    this.rememberPreview(null)
    this.pending = []
    this.refresh()
  }

  async refresh(event) {
    if (event?.type === "pageshow" && !event.persisted) return
    if (event) this.removed = null
    this.request?.abort()
    this.request = new AbortController()
    const { signal } = this.request
    this.messageTarget.textContent = ""
    this.retryTarget.hidden = true
    this.previewTarget.hidden = this.emptyTarget.hidden = true
    this.undoTarget.hidden = !this.removed
    this.itemsTarget.replaceChildren()
    this.incomingTarget.replaceChildren()

    let ids
    try {
      ids = readSaved()
    } catch {
      this.menuTarget.hidden = true
      this.closeMenu()
      this.messageTarget.textContent = this.errorValue
      return
    }
    this.emptyTarget.hidden = ids.length > 0 || this.pending.length > 0
    this.menuTarget.hidden = !ids.length
    if (ids.length) this.prepareTransfer(ids)
    else this.closeMenu()
    const existing = new Set(ids)
    const additions = this.pending.filter(id => !existing.has(id))
    if (this.pending.length && !additions.length) {
      this.messageTarget.textContent = this.duplicateValue
      this.rememberPreview(null)
      this.pending = []
    }
    let loaded = true
    const failed = () => {
      if (signal.aborted) return
      loaded = false
      if (!ids.length) this.emptyTarget.hidden = false
      this.retryTarget.hidden = false
      this.messageTarget.textContent = this.loadErrorValue
    }
    await Promise.all([
      this.load(ids, this.itemsTarget, signal).catch(failed),
      this.showPreview(additions, signal).catch(failed)
    ])
    return loaded && !signal.aborted
  }

  async showPreview(additions, signal) {
    if (!additions.length) return
    await this.load(additions.slice(0, 100), this.incomingTarget, signal)
    if (signal.aborted) return
    this.limitTarget.hidden = additions.length <= 100
    this.limitTarget.querySelector("span").textContent = additions.length
    this.previewTarget.hidden = false
    this.headingTarget.focus()
  }

  async load(ids, target, signal) {
    const pairs = new Map()
    // Limit each catalogue query, not the size of the user's collection.
    for (let i = 0; i < ids.length; i += 100) {
      const headers = { "Content-Type": "application/json" }
      const token = document.querySelector('meta[name="csrf-token"]')
      if (token) headers["X-CSRF-Token"] = token.content
      const response = await fetch(this.urlValue, {
        method: "POST", headers, signal, redirect: "error",
        body: JSON.stringify({ saved_ids: ids.slice(i, i + 100), preview: target === this.incomingTarget })
      })
      if (!response.ok) throw new Error("Catalogue unavailable")
      const html = await response.text()
      if (signal.aborted) return
      // Only Rails-verified pairs share a heading, even across response boundaries.
      const template = document.createElement("template")
      template.innerHTML = html
      for (const work of template.content.querySelectorAll(".saved-work")) {
        const pair = work.dataset.pair
        if (pair && pairs.has(pair)) {
          const first = pairs.get(pair)
          const image = work.querySelector("img")
          if (image) first.querySelector(".saved-placeholder")?.replaceWith(image)
          // Keep the title in the second link's name without a duplicate heading.
          work.querySelector("h3").setAttribute("role", "none")
          first.querySelector(".saved-edition").after(work.querySelector(".saved-edition"))
        } else {
          if (pair) pairs.set(pair, work)
          target.append(work)
        }
      }
    }
  }

  change(update) {
    try {
      const ids = readSaved()
      const next = update(ids)
      writeSaved(next)
    } catch {
      this.messageTarget.textContent = this.errorValue
      return false
    }
    this.dispatch("changed")
    return true
  }

  merge() {
    if (this.change(ids => [...new Set([...ids, ...this.pending])])) this.cancel()
  }

  follow(event) {
    if (event.isTrusted) this.dispatch("follow")
  }

  remove({ currentTarget, isTrusted }) {
    const id = Number(currentTarget.dataset.id)
    let index
    if (!this.change(ids => {
      index = ids.indexOf(id)
      return ids.filter(item => item !== id)
    })) return

    this.removed = index < 0 ? null : { id, index }
    this.refresh()
    this.undoTarget.querySelector("button").focus()
    if (isTrusted && this.removed) this.dispatch("remove")
  }

  async restore() {
    const { id, index } = this.removed
    if (!this.change(ids => {
      if (!ids.includes(id)) ids.splice(index, 0, id)
      return ids
    })) return

    this.removed = null
    await this.refresh()
    this.itemsTarget.querySelector(`[data-id="${id}"]`)?.focus()
  }

  prepareTransfer(ids) {
    const text = snapshot(ids)
    const link = location.origin + location.pathname + "#" + text
    this.codeTarget.replaceChildren()
    this.downloadTarget.href = "data:text/plain;charset=utf-8," + text
    this.linkTarget.value = link
    this.linkTarget.hidden = true
    this.copyButtonTarget.hidden = link.length > 2000
    this.qrButtonTarget.hidden = link.length > 500
    if (link.length > 2000) this.codeTarget.textContent = this.longValue
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.linkTarget.value)
      this.messageTarget.textContent = this.copiedValue
    } catch {
      this.linkTarget.hidden = false
      this.linkTarget.focus()
      this.linkTarget.select()
    }
  }

  async qr() {
    try {
      const { renderSVG } = await import("uqr")
      this.codeTarget.innerHTML = renderSVG(this.linkTarget.value)
    } catch {
      this.messageTarget.textContent = this.loadErrorValue
    }
  }
}
