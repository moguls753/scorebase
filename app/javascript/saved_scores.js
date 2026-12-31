const key = "scorebase.saved.v1"

// The same versioned snapshot works in localStorage, in links and in backup files.
export function snapshot(ids) {
  return "v1." + ids.join(".")
}

export function parseSnapshot(text) {
  if (text === "v1.") return []
  if (!/^v1(?:\.[1-9]\d{0,15})+$/.test(text)) throw new Error("Invalid selection")
  const ids = text.split(".").slice(1).map(Number)
  if (!ids.every(Number.isSafeInteger)) throw new Error("Invalid ID")
  return [...new Set(ids)]
}

export function readSaved() {
  const text = localStorage.getItem(key)
  return text === null ? [] : parseSnapshot(text)
}

export function writeSaved(ids) {
  localStorage.setItem(key, snapshot(ids))
}
