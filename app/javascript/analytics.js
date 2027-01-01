// A separate entry point: blocking this module must not block Turbo or Stimulus.
async function track(name, properties) {
  try {
    const headers = { "Content-Type": "application/json" }
    const token = document.querySelector('meta[name="csrf-token"]')?.content
    if (token) headers["X-CSRF-Token"] = token

    await fetch("/_internal/events", {
      method: "POST",
      headers,
      keepalive: true,
      referrerPolicy: "no-referrer",
      body: JSON.stringify({ events: [{ name, properties, time: Date.now() / 1000 }] })
    })
  } catch {
    // Best effort only. Never retry a blocked request or delay navigation.
  }
}

function trackSaved(action, scoreId) {
  if (document.prerendering) return
  // Cached previews are interactive. Controllers signal changes only after a successful user action.
  if (action !== "add" && action !== "remove" && document.documentElement.hasAttribute("data-turbo-preview")) return

  const properties = { action }
  if (action === "add") {
    if (!Number.isSafeInteger(scoreId) || scoreId <= 0) return
    properties.score_id = scoreId
  } else if (action === "open") {
    const list = document.querySelector('[data-saved-open="ready"]')
    if (!list) return
    list.dataset.savedOpen = "sent"
  }
  track("Saved scores", properties)
}

function trackView() {
  if (document.prerendering) {
    // Repeated loads register the same listener; read the final page at activation.
    document.addEventListener("prerenderingchange", trackView, { once: true })
    return
  }

  if (!document.body.hasAttribute("data-public-page")) return trackSaved("open")
  if (document.documentElement.hasAttribute("data-turbo-preview")) return

  // Turbo can advance a results frame from / to /scores without replacing the body.
  const properties = { page: location.pathname }
  if (document.referrer) {
    try {
      const host = new URL(document.referrer).hostname
      if (host && !host.startsWith("[") && !/^\d+(?:\.\d+){3}$/.test(host)) properties.referring_domain = host
    } catch {
      // An invalid referrer does not invalidate the view.
    }
  }
  track("$view", properties)
}

// A slow image can defer Turbo's untimed initial load until after a real visit.
// Count the entry at DOM readiness, then only visits (including advanced frames).
if (document.readyState === "loading") {
  document.addEventListener("DOMContentLoaded", trackView, { once: true })
} else {
  trackView()
}

document.addEventListener("turbo:load", ({ detail }) => {
  if (detail?.timing?.visitStart != null) trackView()
})
document.addEventListener("buy-redirect:click", ({ detail }) => track(detail.name, detail.properties))
document.addEventListener("stretta-format:switch", ({ detail }) => track("Stretta format switch", { direction: detail.direction }))
document.addEventListener("bookmarks:add", ({ detail }) => trackSaved("add", detail.score_id))
document.addEventListener("bookmarks:remove", () => trackSaved("remove"))
document.addEventListener("saved:remove", () => trackSaved("remove"))
document.addEventListener("saved:open", () => trackSaved("open"))
document.addEventListener("saved:follow", () => trackSaved("follow"))
