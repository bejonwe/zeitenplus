import { Controller } from "@hotwired/stimulus"
import { ensureTimeEntryStyles } from "zeitenplus/time_entry_styles"

// Selectors pinned by engine/spec/contracts/time_span_web_hook_spec.rb.
export const SELECTORS = {
  row: "[data-time-session-row-time-session-id-value]",
  duration: ".font-mono",
  span: "[data-plus-span]"
}

const ENDPOINT = "/api/plus/time_sessions/spans"
const UUID_RE = /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/

let cache = {}
let lastKey = null

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

function formActionSessionId(form) {
  if (!form) return null
  try {
    const path = new URL(form.getAttribute("action") || "", window.location.origin).pathname
    const match = path.match(/\/(?:time-tracking|time_sessions)\/([0-9a-fA-F-]{36})\/?$/)
    return match ? match[1] : null
  } catch {
    return null
  }
}

function registerTarget(byId, id, kind, element) {
  if (!id || !element) return
  if (!byId.has(id)) byId.set(id, [])
  byId.get(id).push({ kind, element })
}

function targetsById() {
  const byId = new Map()

  // 1. Core time list rows (desktop & mobile).
  document.querySelectorAll(SELECTORS.row).forEach((row) => {
    const id = row.dataset.timeSessionRowTimeSessionIdValue
    registerTarget(byId, id, "list", row)
  })

  // 2. Subject dialog review list rows.
  document.querySelectorAll('turbo-frame[id^="subject_time_popover_"]').forEach((frame) => {
    const editingId = formActionSessionId(frame.querySelector('[data-controller~="time-session-form"]'))
    frame.querySelectorAll('[class*="[grid-area:list]"] li').forEach((li) => {
      const editLink = li.querySelector('a[href*="edit="]')
      let id = null
      if (editLink) {
        try {
          id = new URL(editLink.getAttribute("href"), window.location.origin).searchParams.get("edit")
        } catch {
          id = null
        }
      } else if (editingId && li.querySelector(".bg-cream-100")) {
        id = editingId
      }
      registerTarget(byId, id, "review", li)
    })
  })

  // 3. Ticket timeline quiet rows (and assistant report cards).
  document.querySelectorAll('.time-session-card[id^="time_session_"]').forEach((card) => {
    const match = card.id.match(UUID_RE)
    if (match) registerTarget(byId, match[0], "timeline", card)
  })

  return byId
}

function clearBadge(element) {
  delete element.dataset.plusStartTime
  delete element.dataset.plusEndTime
  element.querySelector(SELECTORS.span)?.remove()
}

function renderListRow(row, text) {
  let badge = row.querySelector(SELECTORS.span)
  if (!badge) {
    const duration = row.querySelector(SELECTORS.duration)
    if (!duration) return

    badge = document.createElement("span")
    badge.setAttribute("data-plus-span", "")
    badge.className = "zp-te-span-badge"
    duration.insertAdjacentElement("afterend", badge)
  }

  if (badge.textContent !== text) badge.textContent = text
}

function renderReviewRow(li, text) {
  let badge = li.querySelector(SELECTORS.span)
  if (!badge) {
    const metaLine = li.querySelector(".flex.items-baseline") || li.querySelector('[class*="text-[11px]"]')
    const dateSpan = metaLine?.querySelector(".font-mono")
    if (!metaLine || !dateSpan) return

    metaLine.style.flexWrap = "wrap"
    badge = document.createElement("span")
    badge.setAttribute("data-plus-span", "")
    badge.className = "zp-te-span-badge zp-te-span-badge--review"
    dateSpan.insertAdjacentElement("afterend", badge)
  }

  if (badge.textContent !== text) badge.textContent = text
}

function renderTimelineCard(card, text) {
  let badge = card.querySelector(SELECTORS.span)
  if (!badge) {
    // Quiet branch: put inside .col-start-2 author line so the 3-col grid never shifts.
    const authorLine = card.querySelector(".col-start-2")
    if (authorLine) {
      badge = document.createElement("span")
      badge.setAttribute("data-plus-span", "")
      badge.className = "zp-te-span-badge zp-te-span-badge--timeline"
      authorLine.appendChild(badge)
    } else {
      const metaRow = card.querySelector(".font-mono")?.parentElement
      if (!metaRow) return
      badge = document.createElement("span")
      badge.setAttribute("data-plus-span", "")
      badge.className = "zp-te-span-badge zp-te-span-badge--timeline"
      metaRow.appendChild(badge)
    }
  }

  if (badge.textContent !== text) badge.textContent = text
}

function render(byId, authoritative = false) {
  byId.forEach((targets, id) => {
    const span = cache[id] || (!authoritative && targets[0].element.dataset.plusStartTime
      ? {
          start_time: targets[0].element.dataset.plusStartTime,
          end_time: targets[0].element.dataset.plusEndTime
        }
      : null)

    if (!span || !span.start_time || !span.end_time) {
      if (authoritative) {
        targets.forEach(({ element }) => clearBadge(element))
      }
      return
    }

    const text = `${span.start_time}–${span.end_time}`

    targets.forEach(({ kind, element }) => {
      element.dataset.plusStartTime = span.start_time
      element.dataset.plusEndTime = span.end_time

      if (kind === "review") renderReviewRow(element, text)
      else if (kind === "timeline") renderTimelineCard(element, text)
      else renderListRow(element, text)
    })
  })
}

function request(byId, force) {
  ensureTimeEntryStyles()
  const ids = Array.from(byId.keys())
  if (ids.length === 0) return

  const key = ids.slice().sort().join(",")
  if (!force && key === lastKey) {
    render(byId, false)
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
      render(targetsById(), true)
    })
    .catch(() => {
      // The list is complete without the range; a failed request changes nothing.
    })
}

export function enhanceList(force = false) {
  request(targetsById(), force)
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
  window.addEventListener("zeitenplus:session-saved", () => enhanceList(true))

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
