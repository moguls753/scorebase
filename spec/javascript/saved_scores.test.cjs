const { test } = require("node:test")
const { registerHooks } = require("node:module")
const { pathToFileURL } = require("node:url")
const assert = require("node:assert/strict")
const { parseSnapshot, snapshot, writeSaved } = require("../../app/javascript/saved_scores.js")

test("a snapshot preserves edition IDs and order, not personal data or labels", () => {
  const ids = [42, 17, Number.MAX_SAFE_INTEGER]
  assert.equal(snapshot(ids), "v1.42.17.9007199254740991")
  assert.deepEqual(parseSnapshot(snapshot(ids)), ids)
  assert.deepEqual(parseSnapshot("v1.42.17.42"), [42, 17])
  assert.deepEqual(parseSnapshot(snapshot([])), [])
})

async function listController(t) {
  // Each test starts a new document with its own Turbo navigation listener.
  const page = encodeURIComponent(t.name)
  globalThis.document = new EventTarget()
  globalThis.window = {}
  t.after(() => { delete globalThis.document; delete globalThis.window })
  const hooks = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === "@hotwired/stimulus") {
        return { url: "data:text/javascript,export class Controller {} export class Application { static start() { return {} } }", shortCircuit: true }
      }
      if (specifier === "controllers/application") {
        const url = pathToFileURL(require.resolve("../../app/javascript/controllers/application.js"))
        return { url: `${url}?${page}`, shortCircuit: true }
      }
      if (specifier === "saved_scores") {
        return { url: pathToFileURL(require.resolve("../../app/javascript/saved_scores.js")).href, shortCircuit: true }
      }
      return next(specifier, context)
    }
  })
  t.after(() => hooks.deregister())
  const { default: Saved } = await import(`../../app/javascript/controllers/saved_controller.js?${page}`)
  const list = new Saved()
  for (const target of Saved.targets) list[target + "Target"] = { replaceChildren() {} }
  list.prepareTransfer = () => {}
  list.dispatch = () => {}
  let text = "v1.12"
  const storage = { getItem: () => text, setItem: (_, value) => { text = value } }
  const original = Object.getOwnPropertyDescriptor(globalThis, "localStorage")
  Object.defineProperty(globalThis, "localStorage", { configurable: true, value: storage })
  t.after(() => {
    if (original) Object.defineProperty(globalThis, "localStorage", original)
    else delete globalThis.localStorage
  })
  return list
}

test("list management closes when the last score disappears and stays closed on restore", async t => {
  const list = await listController(t)
  list.load = async () => {}
  list.pending = []
  list.exportTarget.hidden = true
  await list.refresh()
  assert.equal(list.menuTarget.hidden, false)
  list.toggleMenu()
  assert.equal(list.menuTarget.ariaExpanded, "true")
  assert.equal(list.exportTarget.hidden, false)

  writeSaved([])
  await list.refresh()
  assert.equal(list.menuTarget.hidden, true)
  assert.equal(list.emptyTarget.hidden, false)
  assert.equal(list.exportTarget.hidden, true)
  assert.equal(list.menuTarget.ariaExpanded, "false")

  writeSaved([12])
  await list.refresh()
  assert.equal(list.emptyTarget.hidden, true)
  assert.equal(list.menuTarget.hidden, false)
  assert.equal(list.exportTarget.hidden, true)
})

test("an identical copy is already saved, not invalid", async t => {
  const list = await listController(t)
  list.load = async () => {}
  list.rememberPreview = () => {}
  list.invalidValue = "invalid"
  list.duplicateValue = "already saved"
  list.preview("v1.12")
  assert.equal(list.messageTarget.textContent, "already saved")
  list.preview("v1.bad")
  assert.equal(list.messageTarget.textContent, "invalid")
  assert.equal(localStorage.getItem(), "v1.12")
})

test("a failed preview on an empty list allows retry or importing another file", async t => {
  const list = await listController(t)
  writeSaved([])
  list.pending = [42]
  list.load = async (ids, target) => {
    if (target === list.incomingTarget) throw new Error("offline")
  }
  await list.refresh()
  assert.equal(list.retryTarget.hidden, false)
  assert.equal(list.emptyTarget.hidden, false)
  assert.equal(list.previewTarget.hidden, true)
  assert.deepEqual(list.pending, [42])
})

test("preview failure leaves the existing list visible and a retry available", async t => {
  const list = await listController(t)
  list.pending = Array.from({ length: 420 }, (_, i) => 100 + i)
  const calls = []
  list.load = async (ids, target) => {
    calls.push(ids)
    if (target === list.incomingTarget) throw new Error("offline")
  }
  await list.refresh()
  assert.deepEqual(calls[0], [12])
  assert.deepEqual(calls[1], list.pending.slice(0, 100))
  assert.equal(list.emptyTarget.hidden, true)
  assert.equal(list.retryTarget.hidden, false)
  assert.equal(list.previewTarget.hidden, true)
  assert.equal(localStorage.getItem(), "v1.12")
})

test("only confirmation merges new IDs with the latest list; failed writes keep the preview", async t => {
  const list = await listController(t)
  list.pending = [12, 42]
  list.cancel = t.mock.fn()
  const save = localStorage.setItem
  localStorage.setItem = () => { throw new Error("quota") }
  list.merge()
  assert.equal(list.cancel.mock.callCount(), 0)
  assert.equal(localStorage.getItem(), "v1.12")
  localStorage.setItem = save
  save(null, "v1.12.37")
  list.merge()
  assert.equal(localStorage.getItem(), "v1.12.37.42")
  assert.equal(list.cancel.mock.callCount(), 1)
})

test("rejects the whole copy rather than silently importing a partial list", () => {
  for (const value of ["", "v2.12", "v1.12.", "v1.0", "v1.02", "v1.-1", "v1.4.3e5", "v1.9007199254740992"]) {
    assert.throws(() => parseSnapshot(value))
  }
})

test("only a successful trusted toggle signals the direction in fresh storage and the exact new edition", async t => {
  await listController(t)
  const { default: Bookmarks } = await import("../../app/javascript/controllers/bookmarks_controller.js")
  const signals = []
  const controller = Object.assign(new Bookmarks(), {
    ids: new Set([37]), refresh() {}, clear() {}, notify: t.mock.fn(), errorValue: "failed",
    dispatch: (name, options) => signals.push([name, options?.detail, localStorage.getItem()])
  })
  const toggle = isTrusted => controller.toggle({ isTrusted, currentTarget: { dataset: { id: "37" } } })
  toggle(true)
  controller.ids.clear()
  toggle(true)
  toggle(false)
  localStorage.setItem = () => { throw Error("quota") }
  toggle(true)
  assert.deepEqual(signals, [["add", { score_id: 37 }, "v1.12.37"], ["remove", undefined, "v1.12"]])
  assert.equal(localStorage.getItem(), "v1.12.37")
  assert.deepEqual(controller.notify.mock.calls[0].arguments, ["failed"])
})

test("a real removal and link activation signal once; stale tabs, undo, imports and failed writes do not", async t => {
  const list = await listController(t)
  const signals = []
  list.dispatch = (...args) => { if (args[0] !== "changed") signals.push(args) }
  list.refresh = list.cancel = () => {}
  list.undoTarget.querySelector = list.itemsTarget.querySelector = () => ({ focus() {} })
  const remove = () => list.remove({ isTrusted: true, currentTarget: { dataset: { id: "12" } } })
  remove()
  await list.restore()
  writeSaved([42])
  remove()
  list.pending = Array.from({ length: 100 }, (_, i) => i + 1)
  list.merge()
  localStorage.setItem = () => { throw Error("quota") }
  remove()
  list.follow({ isTrusted: false })
  list.follow({ isTrusted: true })
  assert.deepEqual(signals, [["remove"], ["follow"]])
})

async function openingList(t) {
  const list = await listController(t)
  globalThis.location = { hash: "" }
  globalThis.history = { state: {} }
  document.documentElement = { hasAttribute: () => false }
  t.after(() => { delete globalThis.location; delete globalThis.history })
  list.element = { isConnected: true, dataset: {} }
  list.dispatch = t.mock.fn()
  list.load = async () => {}
  return list
}

test("opening requires an initial completed own list, including empty, not a preview or refresh", async t => {
  const list = await openingList(t)
  list.rememberPreview = () => {}
  list.showPreview = async () => {}
  for (const hash of ["#v1.12", "#v1.37", "#invalid"]) {
    location.hash = hash
    await list.fragment()
  }
  location.hash = ""
  history.state.savedPreview = "v1.37"
  await list.fragment()
  history.state = {}
  await list.fragment(new Event("hashchange"))
  list.load = async () => { throw Error("offline") }
  await list.fragment()
  list.load = async () => list.disconnect()
  await list.fragment()
  list.load = async () => {}
  document.documentElement.hasAttribute = () => true
  await list.fragment()
  document.documentElement.hasAttribute = () => false
  assert.equal(list.dispatch.mock.callCount(), 0)
  writeSaved([])
  await list.fragment()
  assert.equal(list.element.dataset.savedOpen, "ready")
  writeSaved([42])
  await list.refresh(new Event("storage"))
  await list.refresh()
  await list.fragment()
  assert.deepEqual(list.dispatch.mock.calls.map(call => call.arguments), [["open"]])
})

test("browser reload and same-page Turbo refresh do not open a list; later visits still do", async t => {
  t.mock.method(performance, "getEntriesByType", type => type === "navigation" ? [{ type: "reload" }] : [])
  const list = await openingList(t)
  document.baseURI = "https://example.test/saved"
  const visit = (action, url) => {
    document.dispatchEvent(new CustomEvent("turbo:visit", { detail: { action, url } }))
    document.baseURI = url
  }
  const render = async () => {
    list.element = { isConnected: true, dataset: {} }
    await list.fragment()
  }
  await render()
  writeSaved([])
  visit("replace", document.baseURI)
  await render()
  assert.equal(list.dispatch.mock.callCount(), 0)

  const saved = document.baseURI
  visit("advance", "https://example.test/")
  visit("restore", saved)
  await render()
  visit("replace", saved)
  await render()
  assert.equal(list.dispatch.mock.callCount(), 1)
  visit("advance", "https://example.test/")
  visit("advance", saved)
  await render()
  visit("advance", "https://example.test/")
  visit("replace", saved)
  await render()
  assert.deepEqual(list.dispatch.mock.calls.map(call => call.arguments), [["open"], ["open"], ["open"]])
})

test("blocked navigation timing cannot prevent loading the saved list", async t => {
  t.mock.method(performance, "getEntriesByType", () => { throw Error("blocked") })
  const list = await openingList(t)
  writeSaved([])
  await list.fragment()
  assert.equal(list.emptyTarget.hidden, false)
})
