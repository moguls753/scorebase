const { test } = require("node:test")
const { registerHooks } = require("node:module")
const { pathToFileURL } = require("node:url")
const assert = require("node:assert/strict")
const { parseSnapshot, snapshot } = require("../../app/javascript/saved_scores.js")

test("a snapshot preserves edition IDs and order, not personal data or labels", () => {
  const ids = [42, 17, Number.MAX_SAFE_INTEGER]
  assert.equal(snapshot(ids), "v1.42.17.9007199254740991")
  assert.deepEqual(parseSnapshot(snapshot(ids)), ids)
  assert.deepEqual(parseSnapshot("v1.42.17.42"), [42, 17])
  assert.deepEqual(parseSnapshot(snapshot([])), [])
})

async function listController(t) {
  const hooks = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === "@hotwired/stimulus") {
        return { url: "data:text/javascript,export class Controller {}", shortCircuit: true }
      }
      if (specifier === "saved_scores") {
        return { url: pathToFileURL(require.resolve("../../app/javascript/saved_scores.js")).href, shortCircuit: true }
      }
      return next(specifier, context)
    }
  })
  t.after(() => hooks.deregister())
  const { default: Saved } = await import("../../app/javascript/controllers/saved_controller.js")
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
