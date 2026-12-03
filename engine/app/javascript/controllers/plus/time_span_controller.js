import { Controller } from "@hotwired/stimulus"

// S7.4 (R1 §5): two optional time inputs in the core time form, labelled in the
// page's language. Typing a valid start and end fills the duration field with
// their wall-clock difference; leaving either empty changes nothing. An edit
// form prefills the span from the row the list enhancement annotated, or — when
// no row carries it — from the session-authenticated engine endpoint.
//
// The core markup stays untouched: this module runs on every `turbo:load` and
// watches the DOM for a form rendered later (the list's edit overlay fetches its
// form and writes it into the page). Without the form or its duration field it
// does nothing, so a page where upstream renamed a thing simply keeps working
// without the enhancement.
//
// Selectors live here, in one object, and are pinned by
// spec/contracts/time_span_web_hook_spec.rb.
export const SELECTORS = {
  form: '[data-controller~="time-session-form"]',
  duration: '[data-time-session-form-target="durationInput"]',
  start: 'input[name="plus[start_time]"]',
  end: 'input[name="plus[end_time]"]'
}

const ENHANCED = "plusTimeSpanEnhanced"
const INPUT_MARKER = "plusTimeSpanInput"

// Kept in step with lalabase_plus.time_sessions.span.* in config/locales.
const LABELS = {
  de: { start: "Start", end: "Ende" },
  en: { start: "Start", end: "End" }
}

let fieldCounter = 0

function labels() {
  const language = (document.documentElement.lang || "en").slice(0, 2).toLowerCase()
  return LABELS[language] || LABELS.en
}

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

// "HH:MM" -> minutes since midnight, anything else -> null.
export function clockMinutes(value) {
  const match = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(String(value || "").trim())
  return match ? Number(match[1]) * 60 + Number(match[2]) : null
}

// The duration for a span as "HH:MM", or null when the pair is not a span.
export function spanDuration(start, end) {
  const startMinutes = clockMinutes(start)
  const endMinutes = clockMinutes(end)
  if (startMinutes === null || endMinutes === null || endMinutes <= startMinutes) return null

  const minutes = endMinutes - startMinutes
  return `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`
}

// The id of an existing entry, read from the form's action. A create action ends
// at the collection (`.../time-tracking` or `.../time_sessions`), an edit action
// carries the id as its last segment.
export function sessionIdFor(form) {
  let path
  try {
    path = new URL(form.getAttribute("action") || "", window.location.origin).pathname
  } catch {
    return null
  }

  const match = path.match(/\/(?:time-tracking|time_sessions)\/([0-9a-fA-F-]{36})\/?$/)
  return match ? match[1] : null
}

function buildField(name, labelText) {
  fieldCounter += 1
  const id = `plus_time_span_${fieldCounter}`

  const wrapper = document.createElement("div")
  wrapper.className = "flex min-w-0 flex-col gap-1"

  const label = document.createElement("label")
  label.className = "block text-xs font-medium text-gray-700 text-left"
  label.htmlFor = id
  label.textContent = labelText

  const input = document.createElement("input")
  input.type = "time"
  input.name = name
  input.id = id
  input.className = "block w-full rounded-lg border border-stroke px-3 py-2 sm:text-sm"
  input.dataset[INPUT_MARKER] = ""

  wrapper.append(label, input)
  return { wrapper, input }
}

function fillDuration(form) {
  const duration = form.querySelector(SELECTORS.duration)
  const start = form.querySelector(SELECTORS.start)
  const end = form.querySelector(SELECTORS.end)
  if (!duration || !start || !end) return

  const value = spanDuration(start.value, end.value)
  if (value && duration.value !== value) duration.value = value
}

async function loadSpan(form, id) {
  const url = new URL(`/api/plus/time_sessions/${encodeURIComponent(id)}/span`, window.location.origin)
  const organisation = organisationId()
  if (organisation) url.searchParams.set("organisation_id", organisation)

  try {
    const response = await fetch(url, {
      headers: { Accept: "application/json" },
      credentials: "same-origin"
    })
    if (!response.ok) return

    const data = await response.json()
    if (!data || !data.start_time || !data.end_time) return

    const start = form.querySelector(SELECTORS.start)
    const end = form.querySelector(SELECTORS.end)
    // Never overwrite what the person already typed while the request ran.
    if (!start || !end || start.value || end.value) return

    start.value = data.start_time
    end.value = data.end_time
    fillDuration(form)
  } catch {
    // A failed lookup leaves the two inputs empty; the core form still saves.
  }
}

function prefill(form) {
  const id = sessionIdFor(form)
  if (!id) return

  const row =
    document.getElementById(`time_session_${id}`) || document.getElementById(`mobile_time_session_${id}`)
  if (row?.dataset.plusStartTime && row.dataset.plusEndTime) {
    const start = form.querySelector(SELECTORS.start)
    const end = form.querySelector(SELECTORS.end)
    if (!start || !end || start.value || end.value) return

    start.value = row.dataset.plusStartTime
    end.value = row.dataset.plusEndTime
    fillDuration(form)
    return
  }

  loadSpan(form, id)
}

export function enhanceForm(form) {
  if (!form || form.dataset[ENHANCED] === "true") return false

  const duration = form.querySelector(SELECTORS.duration)
  if (!duration) return false
  if (form.querySelector(SELECTORS.start) || form.querySelector(SELECTORS.end)) return false

  const container = document.createElement("div")
  container.className = "mt-2 flex items-end gap-2"
  container.setAttribute("data-plus-time-span", "")

  const start = buildField("plus[start_time]", labels().start)
  const end = buildField("plus[end_time]", labels().end)
  container.append(start.wrapper, end.wrapper)
  duration.parentElement?.appendChild(container)

  form.dataset[ENHANCED] = "true"
  start.input.addEventListener("input", () => fillDuration(form))
  end.input.addEventListener("input", () => fillDuration(form))

  prefill(form)
  return true
}

export function enhanceForms() {
  document.querySelectorAll(SELECTORS.form).forEach((form) => enhanceForm(form))
}

let scanQueued = false

function scheduleScan() {
  if (scanQueued) return
  scanQueued = true
  window.setTimeout(() => {
    scanQueued = false
    enhanceForms()
  }, 50)
}

// The core re-renders forms inside Turbo streams and the edit overlay writes one
// into the page itself; neither fires `turbo:load`. A childList observer picks
// them up. Inserted fields are marked, so the observer settles after one pass.
export default class extends Controller {
  connect() {
    enhanceForms()
  }
}

if (typeof document !== "undefined") {
  document.addEventListener("turbo:load", enhanceForms)
  document.addEventListener("turbo:frame-load", enhanceForms)
  document.addEventListener("turbo:render", enhanceForms)

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => {
      enhanceForms()
      observe()
    })
  } else {
    enhanceForms()
    observe()
  }
}

function observe() {
  if (!document.body || document.body.dataset.plusTimeSpanObserver === "true") return
  document.body.dataset.plusTimeSpanObserver = "true"

  new MutationObserver(scheduleScan).observe(document.body, { childList: true, subtree: true })
}
