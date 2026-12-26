import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["current", "link"]
  static values = { queryKeys: Array }

  connect() {
    // Turbo restores a cloned body on Back, but reuses the live <html> element.
    document.documentElement.lang = this.currentTarget.lang
    this.sync()
  }

  // Frame visits update the location but leave both language selectors in place.
  sync() {
    const input = document.getElementById("smart-search-query")
    if (!input && !this.queryKeysValue.length) return

    const query = input ? new URLSearchParams() : this.frameQuery()
    if (input?.value) query.set("draft", input.value)

    for (const link of this.linkTargets) {
      const target = new URL(link.href)
      target.search = query
      if (!input) {
        const path = location.pathname.slice(this.currentTarget.dataset.prefix.length)
        target.pathname = link.dataset.prefix + (path === "/" ? "" : path)
      }
      link.href = target.href
    }
  }

  frameQuery() {
    const params = new URLSearchParams(location.search)
    const query = new URLSearchParams()
    const nestedLanguages = [...params.keys()].filter(name => name.startsWith("language["))
    for (const key of this.queryKeysValue) {
      if (key === "language" && nestedLanguages.length) {
        if (params.has(key) || nestedLanguages.some(name => name !== "language[]")) continue
        const values = params.getAll("language[]")
        if (values.some(value => !value.trim())) continue
        for (const value of values) query.append("language[]", value)
      } else {
        const value = params.getAll(key).at(-1)
        if (value?.trim()) query.set(key, value)
      }
    }
    return query
  }

  close() {
    this.element.open = false
  }

  closeOutside(event) {
    // WebKit can focus the enclosing dialog between pointerdown and click on a link.
    if (event.type === "focusin" && event.target.contains(this.element)) return
    if (!this.element.contains(event.target)) this.close()
  }

  escape(event) {
    if (!this.element.open) return
    event.preventDefault() // Don't also dismiss the mobile dialog.
    this.close()
    this.element.querySelector("summary").focus()
  }
}
