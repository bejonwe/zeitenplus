import { Controller } from "@hotwired/stimulus"

// S7.4 (R1 §5): the web time list shows "14:00–15:30" beside the duration of
// every row that has a span. One page collects its ids and makes ONE batched
// request to the session-authenticated engine endpoint; rows and ids the answer
// does not name stay exactly as they were.
//
// Selectors live here, in one object, and are pinned by
// spec/contracts/time_span_web_hook_spec.rb.
export const SELECTORS = {
  row: "[data-time-session-row-time-session-id-value]",
  duration: ".font-mono",
  span: "[data-plus-span]"
}

const ENDPOINT = "/api/plus/time_sessions/spans"

let cache = {}
let lastKey = null

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

function rowsById() {
  const byId = new Map()

  document.querySelectorAll(SELECTORS.row).forEach((row) => {
    const id = row.dataset.timeSessionRowTimeSessionIdValue
    if (!id) return

    if (!byId.has(id)) byId.set(id, [])
    byId.get(id).push(row)
  })

  return byId
}

function render(byId) {
  byId.forEach((rows, id) => {
    const span = cache[id] || {
      start_time: rows[0].dataset.plusStartTime,
      end_time: rows[0].dataset.plusEndTime
    }
    if (!span || !span.start_time || !span.end_time) return

    const text = `${span.start_time}–${span.end_time}`

    rows.forEach((row) => {
      row.dataset.plusStartTime = span.start_time
      row.dataset.plusEndTime = span.end_time

      let badge = row.querySelector(SELECTORS.span)
      if (!badge) {
        const duration = row.querySelector(SELECTORS.duration)
        if (!duration) return

        badge = document.createElement("span")
        badge.setAttribute("data-plus-span", "")
        badge.style.marginLeft = "0.25rem"
        badge.style.fontSize = "11px"
        badge.style.color = "#6b7280"
        duration.insertAdjacentElement("afterend", badge)
      }

      if (badge.textContent !== text) badge.textContent = text
    })
  })
}

function request(byId, force) {
  const ids = Array.from(byId.keys())
  if (ids.length === 0) return

  const key = ids.slice().sort().join(",")
  // A DOM change that adds no row (a menu, a hover action) must not ask again;
  // a Turbo event or a new set of ids does.
  if (!force && key === lastKey) {
    render(byId)
    return
  }
  lastKey = key

  const url = new URL(ENDPOINT, window.location.origin)
  url.searchParams.set("ids", ids.join(","))
  const organisation = organisationId()
  if (organisation) url.searchParams.set("organisation_id", organisation)

  fetch(url, {
    headers: { Accept: "application/json" },
    credentials: "same-origin"
  })
    .then((response) => (response.ok ? response.json() : null))
    .then((data) => {
      if (!data || !data.spans) return
      cache = data.spans
      render(rowsById())
    })
    .catch(() => {
      // The list is complete without the range; a failed request changes nothing.
    })
}

export function enhanceList(force = false) {
  request(rowsById(), force)
}

let scanQueued = false

function scheduleScan() {
  if (scanQueued) return
  scanQueued = true
  window.setTimeout(() => {
    scanQueued = false
    enhanceList(false)
  }, 50)
}

export default class extends Controller {
  connect() {
    enhanceList(true)
  }
}

if (typeof document !== "undefined") {
  document.addEventListener("turbo:load", () => enhanceList(true))
  document.addEventListener("turbo:frame-load", () => enhanceList(true))
  document.addEventListener("turbo:render", () => enhanceList(true))

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => {
      enhanceList(true)
      observe()
    })
  } else {
    enhanceList(true)
    observe()
  }
}

function observe() {
  if (!document.body || document.body.dataset.plusTimeSpanListObserver === "true") return
  document.body.dataset.plusTimeSpanListObserver = "true"

  new MutationObserver(scheduleScan).observe(document.body, { childList: true, subtree: true })
}
