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
  const originalFetch = globalThis.fetch
  globalThis.fetch = t.mock.fn()
  globalThis.window = { open: t.mock.fn() }
  globalThis.document = Object.assign(new EventTarget(), {
    readyState: "loading",
    body: { hasAttribute: key => key === "data-public-page" },
    documentElement: { hasAttribute: () => false },
    referrer: "https://www.example.test/private?q=secret#fragment",
    title: "secret title",
    querySelector: selector => selector === 'meta[name="csrf-token"]' ? { content: "csrf" } : null
  })
  globalThis.location = new URL("https://example.test/de/scores/23?q=secret#fragment")
  t.after(() => {
    hooks.deregister()
    globalThis.fetch = originalFetch
    delete globalThis.window
    delete globalThis.document
    delete globalThis.location
  })
})

function loadAnalytics() {
  const entry = require.resolve("../../app/javascript/analytics.js")
  delete require.cache[entry]
  require(entry)
}
const turboLoad = (timing = { visitStart: 1, visitEnd: 2 }) =>
  document.dispatchEvent(new CustomEvent("turbo:load", { detail: { timing } }))
const sentEvents = () => fetch.mock.calls.flatMap(call => JSON.parse(call.arguments[1].body).events)

test("import and view never read or write cookies or replay a legacy queue", t => {
  const read = t.mock.fn(() => 'ahoy_events=[{"name":"legacy"}]')
  const write = t.mock.fn()
  Object.defineProperty(document, "cookie", { get: read, set: write })
  loadAnalytics()
  assert.equal(fetch.mock.callCount(), 0)
  const before = Date.now() / 1000
  document.readyState = "interactive"
  document.dispatchEvent(new Event("DOMContentLoaded"))
  assert.equal(fetch.mock.callCount(), 1)
  document.readyState = "complete"
  turboLoad({})
  assert.equal(fetch.mock.callCount(), 1)
  const [url, options] = fetch.mock.calls[0].arguments
  assert.equal(url, "/_internal/events")
  assert.equal(options.method, "POST")
  assert.equal(options.referrerPolicy, "no-referrer")
  assert.equal(options.keepalive, true)
  assert.equal(options.headers["X-CSRF-Token"], "csrf")
  assert.equal(options.headers["Content-Type"], "application/json")
  const [{ time }] = sentEvents()
  assert.ok(time >= before && time <= Date.now() / 1000)
  assert.deepEqual(JSON.parse(options.body), { events: [{ name: "$view", time,
    properties: { page: "/de/scores/23", referring_domain: "www.example.test" } }] })
  assert.equal(read.mock.callCount() + write.mock.callCount(), 0)
})

test("a slow image cannot move the entry view to a Turbo destination or count it twice", () => {
  document.readyState = "interactive"
  loadAnalytics()
  document.dispatchEvent(new Event("DOMContentLoaded"))
  assert.deepEqual(sentEvents().map(event => event.properties.page), ["/de/scores/23"])
  location.pathname = "/about"
  turboLoad()
  document.readyState = "complete"
  turboLoad({})
  assert.deepEqual(sentEvents().map(event => event.properties.page), ["/de/scores/23", "/about"])
})

test("prerender sends only the active page once; subsequent equal-path loads still count", () => {
  document.prerendering = true
  document.readyState = "interactive"
  document.referrer = "https://192.0.2.1/secret"
  loadAnalytics()
  turboLoad({})
  location.pathname = "/scores"
  turboLoad()
  assert.equal(fetch.mock.callCount(), 0)
  document.prerendering = false
  document.dispatchEvent(new Event("prerenderingchange"))
  document.dispatchEvent(new Event("prerenderingchange"))
  document.dispatchEvent(new Event("visibilitychange"))
  document.dispatchEvent(new Event("turbo:render"))
  assert.deepEqual(sentEvents().map(event => event.properties), [{ page: "/scores" }])
  location.search = "?q=other"
  turboLoad()
  turboLoad()
  assert.equal(fetch.mock.callCount(), 3)
})

test("advance frames use the live pathname and each count once, even on the same path", () => {
  document.readyState = "complete"
  location.pathname = "/"
  loadAnalytics()
  location.pathname = "/scores"
  for (const search of ["?q=first", "?q=second"]) {
    location.search = search
    document.dispatchEvent(new Event("turbo:frame-load"))
    turboLoad()
  }
  assert.deepEqual(sentEvents().map(event => event.properties.page), ["/", "/scores", "/scores"])
})

test("a cached preview contributes no extra view and errors are not public pages", () => {
  document.readyState = "interactive"
  document.body.hasAttribute = () => false
  loadAnalytics()
  turboLoad()
  document.body.hasAttribute = key => key === "data-public-page"
  document.documentElement.hasAttribute = key => key === "data-turbo-preview"
  document.dispatchEvent(new Event("turbo:render"))
  turboLoad()
  assert.equal(fetch.mock.callCount(), 0)
  document.documentElement.hasAttribute = () => false
  document.dispatchEvent(new Event("turbo:render"))
  turboLoad()
  assert.equal(fetch.mock.callCount(), 1)
})

async function buyButton() {
  const { default: BuyRedirect } = await import("../../app/javascript/controllers/buy_redirect_controller.js")
  return Object.assign(new BuyRedirect(), {
    hasUrlValue: true, urlValue: "/go/stretta/42", hasScoreIdValue: true, scoreIdValue: 7,
    pageScoreIdValue: 23, placementValue: "edition_list", hasEventValue: true, eventValue: "Stretta click",
    dispatch: (name, options) => document.dispatchEvent(new CustomEvent(`buy-redirect:${name}`, options))
  })
}

test("every activation opens synchronously once, even if analytics is missing, throws, rejects or returns false", async () => {
  const button = await buyButton()
  const activate = () => button.go({ preventDefault() {}, isTrusted: true, detail: 0 })
  activate()
  assert.equal(window.open.mock.callCount(), 1)
  loadAnalytics()
  for (const send of [() => { throw Error("blocked") }, () => Promise.reject(Error("blocked")), () => false]) {
    fetch.mock.mockImplementation(send)
    activate()
  }
  assert.deepEqual(window.open.mock.calls.map(c => c.arguments), Array(4).fill(["/go/stretta/42", "_blank", "noopener"]))
  assert.equal(fetch.mock.callCount(), 3)
})

test("two real activations record two attempts with target, page and placement; a scripted click records none", async () => {
  loadAnalytics()
  const button = await buyButton()
  for (const isTrusted of [true, true, false]) button.go({ preventDefault() {}, isTrusted })
  const click = { name: "Stretta click", properties: { score_id: 7, page_score_id: 23, placement: "edition_list" } }
  assert.deepEqual(sentEvents().map(({ name, properties }) => ({ name, properties })), [click, click])
  assert.equal(window.open.mock.callCount(), 3)
})

test("list actions use the existing transport, never a view, queue, storage read or extra payload", t => {
  document.readyState = "complete"
  document.body.hasAttribute = () => false
  location.pathname = "/saved"
  const read = t.mock.fn()
  const original = Object.getOwnPropertyDescriptor(globalThis, "localStorage")
  Object.defineProperty(globalThis, "localStorage", { configurable: true, get: read })
  t.after(() => {
    if (original) Object.defineProperty(globalThis, "localStorage", original)
    else delete globalThis.localStorage
  })
  Object.defineProperty(document, "cookie", { get: read, set: read })
  loadAnalytics()
  const signal = (name, id = 42) => document.dispatchEvent(new CustomEvent(name, {
    detail: { score_id: id, title: "private", saved_ids: [1, 2] }
  }))
  signal("saved:changed")
  signal("saved:open")
  signal("bookmarks:add", Number.MAX_SAFE_INTEGER + 1)
  document.documentElement.hasAttribute = key => key === "data-turbo-preview"
  signal("saved:follow")
  document.documentElement.hasAttribute = () => false
  assert.equal(fetch.mock.callCount(), 0)
  for (const name of ["bookmarks:add", "bookmarks:remove", "saved:remove", "saved:follow"]) signal(name)
  assert.deepEqual(sentEvents().map(({ name, properties }) => [name, properties]), [
    ["Saved scores", { action: "add", score_id: 42 }], ["Saved scores", { action: "remove" }],
    ["Saved scores", { action: "remove" }], ["Saved scores", { action: "follow" }]
  ])
  for (const { arguments: [url, options] } of fetch.mock.calls) {
    assert.equal(url, "/_internal/events")
    assert.equal(options.keepalive, true)
    assert.equal(options.referrerPolicy, "no-referrer")
    assert.equal(options.headers["X-CSRF-Token"], "csrf")
  }
  assert.equal(read.mock.callCount(), 0)
  fetch.mock.mockImplementation(() => { throw Error("blocked") })
  signal("saved:remove")
  fetch.mock.mockImplementation(() => Promise.reject(Error("offline")))
  signal("saved:follow")
  assert.equal(fetch.mock.callCount(), 6)
})

test("only a ready, active list opens once, regardless of controller and module load order", () => {
  const list = { dataset: { savedOpen: "ready" } }
  document.querySelector = selector => selector === '[data-saved-open="ready"]' && list.dataset.savedOpen === "ready" ? list : null
  document.readyState = "interactive"
  document.body.hasAttribute = () => false
  document.prerendering = true
  loadAnalytics()
  document.dispatchEvent(new Event("saved:open"))
  assert.equal(fetch.mock.callCount(), 0)
  document.prerendering = false
  document.dispatchEvent(new Event("prerenderingchange"))
  turboLoad({})
  turboLoad()
  document.dispatchEvent(new Event("saved:open"))
  assert.equal(fetch.mock.callCount(), 1)
  list.dataset.savedOpen = "ready"
  document.dispatchEvent(new Event("saved:open"))
  turboLoad()
  assert.deepEqual(sentEvents().map(event => event.properties), [{ action: "open" }, { action: "open" }])
})

test("an interactive Turbo preview counts successful changes but not a view, list open or follow", () => {
  document.readyState = "interactive"
  document.documentElement.hasAttribute = key => key === "data-turbo-preview"
  const list = { dataset: { savedOpen: "ready" } }
  document.querySelector = selector => selector === '[data-saved-open="ready"]' ? list : null
  loadAnalytics()
  turboLoad()
  document.dispatchEvent(new Event("saved:open"))
  document.dispatchEvent(new Event("saved:follow"))
  assert.equal(fetch.mock.callCount(), 0)

  const add = () => document.dispatchEvent(new CustomEvent("bookmarks:add", { detail: { score_id: 42 } }))
  add()
  document.dispatchEvent(new Event("bookmarks:remove"))
  document.dispatchEvent(new Event("saved:remove"))
  document.prerendering = true
  add()
  document.dispatchEvent(new Event("bookmarks:remove"))
  document.prerendering = false
  document.documentElement.hasAttribute = () => false
  turboLoad()
  assert.deepEqual(sentEvents().map(({ name, properties }) => [name, properties]), [
    ["Saved scores", { action: "add", score_id: 42 }], ["Saved scores", { action: "remove" }],
    ["Saved scores", { action: "remove" }], ["$view", { page: "/de/scores/23", referring_domain: "www.example.test" }]
  ])
})
