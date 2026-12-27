// Run offline with Node 22.15+ (node --test spec/javascript/stretta_format_controller.test.cjs).
const { test } = require("node:test")
const assert = require("node:assert/strict")
const { registerHooks } = require("node:module")

test("a format switch records only its direction, never a partner click", async t => {
  // The request specs cover the Stimulus bindings on the rendered links.
  const hooks = registerHooks({
    resolve(specifier, context, next) {
      if (specifier === "@hotwired/stimulus") {
        return { url: "data:text/javascript,export class Controller {}", shortCircuit: true }
      }
      return next(specifier, context)
    }
  })
  t.after(() => hooks.deregister())
  const send = t.mock.fn()
  const originalFetch = globalThis.fetch
  globalThis.fetch = send
  globalThis.document = Object.assign(new EventTarget(), { readyState: "loading", querySelector: () => null })
  t.after(() => {
    globalThis.fetch = originalFetch
    delete globalThis.document
  })
  const { default: StrettaFormat } = await import("../../app/javascript/controllers/stretta_format_controller.js")
  assert.equal(StrettaFormat.values?.direction, String)
  const controller = new StrettaFormat()
  controller.dispatch = (name, options) => document.dispatchEvent(new CustomEvent(`stretta-format:${name}`, options))
  controller.track({ isTrusted: true }) // No measurement listener loaded yet.
  await import("../../app/javascript/analytics.js")
  controller.track({ isTrusted: false })
  assert.equal(send.mock.callCount(), 0)

  for (const direction of ["print_to_download", "download_to_print"]) {
    controller.directionValue = direction
    controller.track({ isTrusted: true })
    assert.equal(send.mock.callCount(), 1)
    const { events } = JSON.parse(send.mock.calls[0].arguments[1].body)
    assert.equal(events.length, 1)
    assert.equal(events[0].name, "Stretta format switch")
    assert.deepEqual(events[0].properties, { direction })
    send.mock.resetCalls()
  }
})
