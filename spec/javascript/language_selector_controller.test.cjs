const { beforeEach, test } = require("node:test")
const assert = require("node:assert/strict")
const { registerHooks } = require("node:module")

beforeEach(t => {
  const hooks = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === "@hotwired/stimulus") {
        return { url: "data:text/javascript,export class Controller {}", shortCircuit: true }
      }
      return next(specifier, context)
    }
  })
  t.after(() => {
    hooks.deregister()
    delete globalThis.location
    delete globalThis.document
  })
})

test("the language selector follows the live frame URL and restores the cached page language", async () => {
  const { default: LanguageSelector } = await import("../../app/javascript/controllers/language_selector_controller.js")
  const selector = new LanguageSelector()
  const link = { href: "https://example.test/?q=old", dataset: { prefix: "" } }
  selector.linkTargets = [link]
  selector.currentTarget = { lang: "de", dataset: { prefix: "/de" } }
  selector.queryKeysValue = ["q", "instrument", "language", "sort", "page"]
  globalThis.document = { documentElement: { lang: "en" }, getElementById: () => null }
  globalThis.location = new URL("https://example.test/de?q=Prelude")
  selector.connect()
  assert.equal(document.documentElement.lang, "de")
  assert.equal(link.href, "https://example.test/?q=Prelude")

  globalThis.location = new URL("https://example.test/de/scores?q=F%C3%AAte+%26+Bach&instrument=piano&sort=title&page=2&token=private")
  selector.sync()
  assert.equal(link.href, "https://example.test/scores?q=F%C3%AAte+%26+Bach&instrument=piano&sort=title&page=2")

  globalThis.location = new URL("https://example.test/de/scores?language[]=Latin&language[]=German&sort[]=title&page=2&token=private")
  selector.sync()
  assert.equal(link.href, "https://example.test/scores?language%5B%5D=Latin&language%5B%5D=German&page=2")

  globalThis.location = new URL("https://example.test/de/scores?language=German&q[]=private&instrument[]=piano")
  selector.sync()
  assert.equal(link.href, "https://example.test/scores?language=German")

  for (const invalid of ["language[][token]=private", "language[][]=Latin", "language=Latin", "language[]=+"]) {
    globalThis.location = new URL(`https://example.test/de/scores?language[]=German&${invalid}&sort[host]=private`)
    selector.sync()
    assert.equal(link.href, "https://example.test/scores")
  }

  globalThis.location = new URL("https://example.test/de/scores?q=Next&instrument=&host=external")
  selector.sync()
  assert.equal(link.href, "https://example.test/scores?q=Next")

  globalThis.location = new URL("https://example.test/de/christmas/choir?q=Carol&language[]=Latin&language[]=German")
  selector.queryKeysValue = ["q", "sort", "page"]
  selector.sync()
  assert.equal(link.href, "https://example.test/christmas/choir?q=Carol")

  globalThis.location = new URL("https://example.test/de/smart-search?q=old&refinement=private")
  const input = { value: "Unsaved & edited" }
  document.getElementById = id => id === "smart-search-query" ? input : null
  selector.queryKeysValue = []
  link.href = "https://example.test/smart-search?draft=old"
  selector.sync()
  assert.equal(link.href, "https://example.test/smart-search?draft=Unsaved+%26+edited")

  input.value = ""
  selector.sync()
  assert.equal(link.href, "https://example.test/smart-search")
})

test("a hub finder transfers the live input only on a language visit to the same directory", async t => {
  const { default: ListFilter } = await import("../../app/javascript/controllers/list_filter_controller.js")
  const filter = new ListFilter()
  const url = "https://example.test/de/composers"
  globalThis.document = { querySelectorAll: () => [{ href: url }], addEventListener() {} }
  filter.inputTarget = { id: "hub-finder-composers_index", value: "Bach" }

  const destination = { value: "" }
  const newBody = { querySelector: selector => selector === "#hub-finder-composers_index" ? destination : null }
  filter.startVisit({ detail: { action: "advance", url } })
  filter.inputTarget.value = "  Bach  "
  filter.transferSearch({ detail: { newBody } })
  assert.equal(destination.value, "  Bach  ")

  filter.startVisit({ detail: { action: "restore", url } })
  filter.inputTarget.value = "Mozart"
  filter.transferSearch({ detail: { newBody } })
  assert.equal(destination.value, "  Bach  ")

  filter.startVisit({ detail: { action: "advance", url: "https://example.test/artists" } })
  filter.transferSearch({ detail: { newBody } })
  assert.equal(destination.value, "  Bach  ")

  const localized = new ListFilter()
  localized.inputTarget = destination
  localized.hasInputTarget = true
  localized.groupTargets = localized.alphabetLinkTargets = []
  localized.performSearch = t.mock.fn()
  localized.connect()
  assert.deepEqual(localized.performSearch.mock.calls.map(call => call.arguments), [["Bach"]])
})
