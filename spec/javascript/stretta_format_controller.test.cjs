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
  const track = t.mock.fn()
  globalThis.window = { ahoy: { track } }
  t.after(() => { delete globalThis.window })
  const { default: StrettaFormat } = await import("../../app/javascript/controllers/stretta_format_controller.js")
  assert.equal(StrettaFormat.values?.direction, String)
  const controller = new StrettaFormat()
  assert.equal(track.mock.callCount(), 0)

  for (const direction of ["print_to_download", "download_to_print"]) {
    controller.directionValue = direction
    controller.track()
    assert.deepEqual(track.mock.calls.map(call => call.arguments), [["Stretta format switch", { direction }]])
    track.mock.resetCalls()
  }

  delete window.ahoy
  assert.doesNotThrow(() => controller.track())
})
