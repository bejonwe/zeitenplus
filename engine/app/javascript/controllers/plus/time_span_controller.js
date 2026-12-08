import { Controller } from "@hotwired/stimulus"
import {
  clockMinutes,
  formatClock,
  formatCompactDuration,
  parseDurationMinutes,
  reconcileTimeFields,
  spanDuration,
  zonedNow,
  elapsedMinutesSince
} from "zeitenplus/time_entry_math"
import { t } from "zeitenplus/time_entry_i18n"
import { ensureTimeEntryStyles } from "zeitenplus/time_entry_styles"

// Selectors pinned by engine/spec/contracts/time_span_web_hook_spec.rb.
export const SELECTORS = {
  form: '[data-controller~="time-session-form"]',
  duration: '[data-time-session-form-target="durationInput"]',
  start: 'input[name="plus[start_time]"]',
  end: 'input[name="plus[end_time]"]'
}

const ENHANCED = "plusTimeSpanEnhanced"
const INPUT_MARKER = "plusTimeSpanInput"
const BACKDROP_ID = "zp-te-backdrop"

// Kept in step with zeitenplus.time_sessions.span.* in config/locales.
const LABELS = {
  de: { start: "Start", end: "Ende" },
  en: { start: "Start", end: "End" }
}

const QUICK_DURATIONS = [
  { label: "15m", value: "00:15", minutes: 15 },
  { label: "30m", value: "00:30", minutes: 30 },
  { label: "45m", value: "00:45", minutes: 45 },
  { label: "1h", value: "01:00", minutes: 60 },
  { label: "1:30", value: "01:30", minutes: 90 },
  { label: "2h", value: "02:00", minutes: 120 }
]

let fieldCounter = 0

export { clockMinutes, spanDuration }

function labels() {
  const language = (document.documentElement.lang || "en").slice(0, 2).toLowerCase()
  return LABELS[language] || LABELS.en
}

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

function activeTimeZone() {
  return window.__zeitenplusActive?.timeZone || undefined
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

function buildField(name, labelText, extraAction) {
  fieldCounter += 1
  const id = `plus_time_span_${fieldCounter}`

  const wrapper = document.createElement("div")
  wrapper.className = "zp-te-field"

  const labelRow = document.createElement("div")
  labelRow.className = "zp-te-label-row"

  const label = document.createElement("label")
  label.className = "zp-te-label"
  label.htmlFor = id
  label.textContent = labelText
  labelRow.appendChild(label)
  if (extraAction) labelRow.appendChild(extraAction)

  const input = document.createElement("input")
  input.type = "time"
  input.name = name
  input.id = id
  input.className = "zp-te-input"
  input.dataset[INPUT_MARKER] = ""

  wrapper.append(labelRow, input)
  return { wrapper, input }
}

function buildHidden(name, value = "") {
  const input = document.createElement("input")
  input.type = "hidden"
  input.name = name
  input.value = value
  return input
}

function closeSubjectPanel(panel) {
  if (!panel) return
  panel.classList.add("hidden")
  syncDialogBackdrop()
}

function ensureBackdrop() {
  if (!document.body) return null
  let backdrop = document.getElementById(BACKDROP_ID)
  if (!backdrop) {
    backdrop = document.createElement("div")
    backdrop.id = BACKDROP_ID
    backdrop.className = "zp-te-backdrop"
    backdrop.hidden = true
    backdrop.addEventListener("click", () => {
      document.querySelectorAll('[data-zp-te-dialog="true"]:not(.hidden)').forEach((panel) => {
        panel.classList.add("hidden")
      })
      syncDialogBackdrop()
    })
    document.body.appendChild(backdrop)
  }
  return backdrop
}

export function syncDialogBackdrop() {
  const backdrop = ensureBackdrop()
  if (!backdrop) return

  const hasOpenDialog = Boolean(document.querySelector('[data-zp-te-dialog="true"]:not(.hidden)'))
  backdrop.hidden = !hasOpenDialog
}

function appendCloseButton(card, panel) {
  if (!card || !panel) return
  if (card.querySelector(":scope > .zp-te-close-btn")) return

  const closeBtn = document.createElement("button")
  closeBtn.type = "button"
  closeBtn.className = "zp-te-close-btn"
  closeBtn.title = t("close")
  closeBtn.setAttribute("aria-label", t("close"))
  closeBtn.innerHTML = '<i class="bi bi-x-lg" aria-hidden="true"></i>'
  closeBtn.addEventListener("click", (event) => {
    event.preventDefault()
    event.stopPropagation()
    closeSubjectPanel(panel)
  })
  card.appendChild(closeBtn)
}

export function enhanceSubjectDialogs() {
  ensureTimeEntryStyles()
  document.querySelectorAll('turbo-frame[id^="subject_time_popover_"]').forEach((frame) => {
    const panel = frame.closest('[data-neo-inline-popover-target="panel"]')
    if (!panel) return

    panel.dataset.zpTeDialog = "true"
    frame.dataset.zpTeFrame = "true"

    const hasReview = Boolean(frame.querySelector('[class*="[grid-area:list]"]'))
    frame.dataset.zpTeHasReview = hasReview ? "true" : "false"

    const card = frame.firstElementChild
    if (card && card.tagName === "DIV" && card.classList.contains("rounded-xl")) {
      card.dataset.zpTeCard = "true"
      card.dataset.zpTeHasReview = hasReview ? "true" : "false"

      const formPane = card.querySelector('[class*="[grid-area:form]"]')
      if (formPane) {
        formPane.dataset.zpTeFormPane = "true"
        const headingRow = formPane.firstElementChild
        if (headingRow && !headingRow.matches("form")) {
          headingRow.classList.add("zp-te-dialog-head")
        }
      }

      card.querySelectorAll('[class*="[grid-area:summary]"], [class*="[grid-area:list]"]').forEach((pane) => {
        pane.dataset.zpTeReviewPane = "true"
      })

      appendCloseButton(card, panel)
    }
  })

  syncDialogBackdrop()
}

function restructureSubjectForm(form, duration) {
  const formPane = form.closest('[data-zp-te-form-pane="true"]')
  const headingRow = formPane?.firstElementChild
  if (headingRow && !headingRow.matches("form")) {
    headingRow.classList.add("zp-te-dialog-head")
  }

  const row = duration.parentElement
  const dateInput = form.querySelector('input[name="time_session[occurred_on]"]')
  if (!row || !dateInput) return null

  const unitSpan = row.querySelector("span")
  const primaryGrid = document.createElement("div")
  primaryGrid.className = "zp-te-primary-row"

  const dateField = document.createElement("div")
  dateField.className = "zp-te-field"
  const dateLabel = document.createElement("label")
  dateLabel.className = "zp-te-label"
  dateLabel.htmlFor = dateInput.id || ""
  dateLabel.textContent = t("date")
  dateInput.className = "zp-te-input"
  dateField.append(dateLabel, dateInput)

  const durField = document.createElement("div")
  durField.className = "zp-te-field"
  const durLabel = document.createElement("label")
  durLabel.className = "zp-te-label"
  durLabel.htmlFor = duration.id || ""
  durLabel.textContent = t("duration")
  const durWrap = document.createElement("div")
  durWrap.className = "zp-te-duration-wrap"
  duration.className = "zp-te-input"
  durWrap.appendChild(duration)
  if (unitSpan) {
    unitSpan.className = "zp-te-duration-unit"
    durWrap.appendChild(unitSpan)
  }
  durField.append(durLabel, durWrap)

  primaryGrid.append(dateField, durField)
  row.replaceWith(primaryGrid)

  const descInput = form.querySelector('[name="time_session[description]"]')
  if (descInput && descInput.parentElement) {
    const descWrap = descInput.parentElement
    descWrap.classList.add("zp-te-desc-wrap")
    if (!descWrap.querySelector("label")) {
      const descLabel = document.createElement("label")
      descLabel.className = "zp-te-label"
      descLabel.htmlFor = descInput.id || ""
      descLabel.textContent = t("description")
      descWrap.prepend(descLabel)
    }
    descInput.className = "zp-te-input zp-te-input--text"
  }

  const submitBtn = form.querySelector('button[type="submit"], input[type="submit"]')
  if (submitBtn?.parentElement) {
    submitBtn.parentElement.classList.add("zp-te-actions")
  }

  return primaryGrid
}

function enhanceModalLayout(form, duration) {
  const modalBox =
    form.closest('[style*="max-width: 500px"]') ||
    form.closest('[id^="time-session-overlay-"] > div')
  if (modalBox) modalBox.classList.add("zp-te-modal-enhanced")

  return duration.closest(".grid") || duration.parentElement
}

function buildQuickChips(onSelect) {
  const row = document.createElement("div")
  row.className = "zp-te-quick-chips"

  const buttons = QUICK_DURATIONS.map((preset) => {
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "zp-te-chip"
    btn.textContent = preset.label
    btn.dataset.minutes = String(preset.minutes)
    btn.dataset.value = preset.value
    btn.addEventListener("click", () => onSelect(preset))
    row.appendChild(btn)
    return btn
  })

  return { row, buttons }
}

function subjectIdsFromForm(form) {
  const projectInput = form.querySelector('[name="time_session[project_id]"]')
  const ticketInput = form.querySelector('[name="time_session[ticket_id]"]')
  const meetingInput = form.querySelector('[name="time_session[meeting_id]"]')
  return {
    projectId: projectInput?.value?.trim() || "",
    ticketId: ticketInput?.value?.trim() || "",
    meetingId: meetingInput?.value?.trim() || ""
  }
}

function prefillFormFromActive(form, activeSession, stateHelpers) {
  if (!activeSession) return

  const dateInput = form.querySelector('input[name="time_session[occurred_on]"]')
  const descInput = form.querySelector('[name="time_session[description]"]')
  const tagInput = form.querySelector('[name="time_session[tag_list]"]')
  const activeIdInput = form.querySelector('input[name="plus[active_time_session_id]"]')
  const durationInput = form.querySelector(SELECTORS.duration)
  const startInput = form.querySelector(SELECTORS.start)
  const endInput = form.querySelector(SELECTORS.end)

  if (dateInput && activeSession.occurred_on) dateInput.value = activeSession.occurred_on
  if (startInput && activeSession.start_time) startInput.value = activeSession.start_time
  if (descInput && activeSession.description && !descInput.value) descInput.value = activeSession.description
  if (tagInput && activeSession.tag_list && activeSession.tag_list.length > 0 && !tagInput.value) {
    tagInput.value = Array.isArray(activeSession.tag_list) ? activeSession.tag_list.join(", ") : String(activeSession.tag_list)
    const details = tagInput.closest("details")
    if (details) details.open = true
  }
  if (activeIdInput) activeIdInput.value = activeSession.id

  const now = zonedNow(activeTimeZone())
  const startMin = clockMinutes(activeSession.start_time)
  if (endInput && activeSession.occurred_on === now.isoDate && startMin !== null && now.minutes > startMin) {
    endInput.value = now.clock
    stateHelpers.applyReconciliation("end")
  } else {
    if (endInput) endInput.value = ""
    if (durationInput) durationInput.value = ""
    stateHelpers.applyReconciliation("init")
    durationInput?.focus()
  }
}

function renderActiveBannerIfNeeded(form, stateHelpers) {
  if (sessionIdFor(form)) return

  const { ticketId, meetingId } = subjectIdsFromForm(form)
  if (!ticketId && !meetingId) return

  const existingBanner = form.querySelector(".zp-te-active-banner")
  const activeIdInput = form.querySelector('input[name="plus[active_time_session_id]"]')
  if (activeIdInput?.value) {
    existingBanner?.remove()
    return
  }

  const pending = window.__zeitenplusActive?.consumePendingFinish?.(ticketId, meetingId)
  if (pending) {
    existingBanner?.remove()
    prefillFormFromActive(form, pending, stateHelpers)
    return
  }

  const active = window.__zeitenplusActive?.getSessionForSubject?.(ticketId, meetingId)
  if (!active) {
    existingBanner?.remove()
    return
  }

  if (existingBanner && existingBanner.dataset.activeId === active.id) return
  existingBanner?.remove()

  const banner = document.createElement("div")
  banner.className = "zp-te-active-banner"
  banner.dataset.activeId = active.id

  const elapsed = elapsedMinutesSince(active.occurred_on, active.start_time, activeTimeZone())
  const head = document.createElement("div")
  head.className = "zp-te-active-banner-head"
  const dot = document.createElement("span")
  dot.className = "zp-te-pulse-dot"
  const text = document.createElement("span")
  text.textContent = t("runningSince", { time: active.start_time })
  const meta = document.createElement("span")
  meta.className = "zp-te-active-banner-meta"
  meta.textContent = `(${formatCompactDuration(elapsed)})`
  head.append(dot, text, meta)

  const actions = document.createElement("div")
  actions.className = "zp-te-active-banner-actions"

  const applyBtn = document.createElement("button")
  applyBtn.type = "button"
  applyBtn.className = "zp-te-active-btn zp-te-active-btn--primary"
  applyBtn.textContent = t("applyToForm")
  applyBtn.addEventListener("click", () => {
    banner.remove()
    prefillFormFromActive(form, active, stateHelpers)
  })

  const discardBtn = document.createElement("button")
  discardBtn.type = "button"
  discardBtn.className = "zp-te-active-btn zp-te-active-btn--ghost"
  discardBtn.textContent = t("discardLabel")
  discardBtn.addEventListener("click", async () => {
    discardBtn.disabled = true
    const ok = await window.__zeitenplusActive?.discardSession?.(active.id)
    if (ok) banner.remove()
    else discardBtn.disabled = false
  })

  actions.append(applyBtn, discardBtn)
  banner.append(head, actions)
  form.prepend(banner)
}

function addStartWorkButton(form, stateHelpers) {
  if (sessionIdFor(form)) return
  if (form.querySelector(".zp-te-start-btn")) return

  const submitBtn = form.querySelector('button[type="submit"], input[type="submit"]')
  const actionsRow = submitBtn?.parentElement
  if (!actionsRow) return

  const startBtn = document.createElement("button")
  startBtn.type = "button"
  startBtn.className = "zp-te-start-btn"
  startBtn.innerHTML = `<i class="bi bi-play-fill" aria-hidden="true"></i><span>${t("startWork")}</span>`

  startBtn.addEventListener("click", async () => {
    const { projectId, ticketId, meetingId } = subjectIdsFromForm(form)
    if (!projectId) {
      stateHelpers.showError(t("selectProjectFirst"))
      form.querySelector('[name="time_session[project_id]"]')?.focus()
      return
    }

    const startInput = form.querySelector(SELECTORS.start)
    const dateInput = form.querySelector('input[name="time_session[occurred_on]"]')
    const descInput = form.querySelector('[name="time_session[description]"]')
    const tagInput = form.querySelector('[name="time_session[tag_list]"]')

    startBtn.disabled = true
    const labelSpan = startBtn.querySelector("span")
    if (labelSpan) labelSpan.textContent = t("starting")

    try {
      const created = await startActiveWorkRequest({
        project_id: projectId,
        ticket_id: ticketId || undefined,
        meeting_id: meetingId || undefined,
        occurred_on: dateInput?.value || undefined,
        start_time: startInput?.value || undefined,
        description: descInput?.value || undefined,
        tag_list: tagInput?.value || undefined
      })

      if (created) {
        const panel = form.closest('[data-zp-te-dialog="true"]')
        if (panel) {
          closeSubjectPanel(panel)
        } else {
          const cancelBtn = form.querySelector('[data-action*="closeModal"], [data-action*="modal#close"]')
          cancelBtn?.click()
        }
        window.dispatchEvent(new CustomEvent("zeitenplus:active-updated"))
      } else {
        stateHelpers.showError(t("genericError"))
      }
    } finally {
      startBtn.disabled = false
      if (labelSpan) labelSpan.textContent = t("startWork")
    }
  })

  submitBtn.insertAdjacentElement("afterend", startBtn)
}

async function startActiveWorkRequest(payload) {
  const orgId = organisationId()
  if (!orgId) return null

  const url = new URL("/api/plus/time_sessions/active", window.location.origin)
  url.searchParams.set("organisation_id", orgId)
  const csrf = document.querySelector('meta[name="csrf-token"]')?.content || ""

  const response = await fetch(url, {
    method: "POST",
    credentials: "same-origin",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
      "X-CSRF-Token": csrf
    },
    body: JSON.stringify(payload)
  })
  return response.ok ? response.json() : null
}

async function loadSpan(form, id, onPrefilled) {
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
    onPrefilled(true)
  } catch {
    // A failed lookup leaves the two inputs empty; the core form still saves.
  }
}

function prefill(form, onPrefilled) {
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
    onPrefilled(true)
    return
  }

  loadSpan(form, id, onPrefilled)
}

export function enhanceForm(form) {
  ensureTimeEntryStyles()
  enhanceSubjectDialogs()

  if (!form || form.dataset[ENHANCED] === "true") return false

  const duration = form.querySelector(SELECTORS.duration)
  if (!duration) return false
  if (form.querySelector(SELECTORS.start) || form.querySelector(SELECTORS.end)) return false

  const isSubjectPopover = Boolean(form.closest('turbo-frame[id^="subject_time_popover_"]'))
  const anchorEl = isSubjectPopover ? restructureSubjectForm(form, duration) : enhanceModalLayout(form, duration)
  if (!anchorEl) return false

  let lastDriver = null
  let hadExistingSpan = false

  const startNowBtn = document.createElement("button")
  startNowBtn.type = "button"
  startNowBtn.className = "zp-te-now-btn"
  startNowBtn.textContent = t("now")

  const endNowBtn = document.createElement("button")
  endNowBtn.type = "button"
  endNowBtn.className = "zp-te-now-btn"
  endNowBtn.textContent = t("now")

  const clearBtn = document.createElement("button")
  clearBtn.type = "button"
  clearBtn.className = "zp-te-clear-btn"
  clearBtn.title = t("clearTime")
  clearBtn.setAttribute("aria-label", t("clearTime"))
  clearBtn.hidden = true
  clearBtn.innerHTML = '<i class="bi bi-x-lg" aria-hidden="true"></i>'

  const endActions = document.createElement("span")
  endActions.className = "zp-te-end-actions"
  endActions.append(endNowBtn, clearBtn)

  const start = buildField("plus[start_time]", labels().start, startNowBtn)
  const end = buildField("plus[end_time]", labels().end, endActions)

  const sep = document.createElement("span")
  sep.className = "zp-te-span-sep"
  sep.setAttribute("aria-hidden", "true")
  sep.textContent = "–"

  const spanGrid = document.createElement("div")
  spanGrid.className = "zp-te-span-grid"
  spanGrid.append(start.wrapper, sep, end.wrapper)

  const hint = document.createElement("div")
  hint.className = "zp-te-hint"
  hint.textContent = t("hintDefault")

  const clearInput = buildHidden("plus[clear_span]", "0")
  const activeIdInput = buildHidden("plus[active_time_session_id]", "")

  const container = document.createElement("div")
  container.className = "zp-te-span-box"
  container.setAttribute("data-plus-time-span", "")
  container.append(spanGrid, hint, clearInput, activeIdInput)

  const { row: chipsRow, buttons: chipButtons } = buildQuickChips((preset) => {
    duration.value = preset.value
    applyReconciliation("duration")
  })

  anchorEl.insertAdjacentElement("afterend", chipsRow)
  chipsRow.insertAdjacentElement("afterend", container)

  const syncQuickChips = () => {
    const minutes = parseDurationMinutes(duration.value)
    chipButtons.forEach((btn) => {
      btn.classList.toggle("zp-te-chip--active", Number(btn.dataset.minutes) === minutes)
    })
  }

  const syncClearButton = () => {
    clearBtn.hidden = !start.input.value && !end.input.value
  }

  const renderHint = (status) => {
    hint.className = "zp-te-hint"
    if (status === "end_before_start") {
      hint.classList.add("zp-te-hint--error")
      hint.textContent = t("hintEndBeforeStart")
    } else if (status === "past_midnight") {
      hint.classList.add("zp-te-hint--warn")
      hint.textContent = t("hintPastMidnight")
    } else if (status === "before_midnight") {
      hint.classList.add("zp-te-hint--warn")
      hint.textContent = t("hintBeforeMidnight")
    } else if (status === "start_only") {
      hint.classList.add("zp-te-hint--warn")
      hint.textContent = t("hintStartOnly")
    } else if (status === "valid" && start.input.value && end.input.value && duration.value) {
      hint.classList.add("zp-te-hint--ok")
      hint.textContent = t("hintValidSpan", {
        start: start.input.value,
        end: end.input.value,
        duration: duration.value
      })
    } else {
      hint.textContent = t("hintDefault")
    }
  }

  const applyReconciliation = (changed) => {
    const result = reconcileTimeFields({
      changed,
      start: start.input.value,
      end: end.input.value,
      duration: duration.value,
      lastDriver
    })

    lastDriver = result.lastDriver
    if (start.input.value !== result.start) start.input.value = result.start
    if (end.input.value !== result.end) end.input.value = result.end
    if (changed !== "duration" && duration.value !== result.duration) {
      duration.value = result.duration
    }

    if (start.input.value || end.input.value) {
      clearInput.value = "0"
    }

    syncQuickChips()
    syncClearButton()
    renderHint(result.status)
    return result
  }

  const stateHelpers = {
    applyReconciliation,
    showError(message) {
      hint.className = "zp-te-hint zp-te-hint--error"
      hint.textContent = message
    }
  }

  form.dataset[ENHANCED] = "true"
  form._zpApplyActiveBanner = () => renderActiveBannerIfNeeded(form, stateHelpers)

  start.input.addEventListener("input", () => applyReconciliation("start"))
  start.input.addEventListener("change", () => applyReconciliation("start"))
  end.input.addEventListener("input", () => applyReconciliation("end"))
  end.input.addEventListener("change", () => applyReconciliation("end"))
  duration.addEventListener("input", () => applyReconciliation("duration"))
  duration.addEventListener("change", () => applyReconciliation("duration"))

  startNowBtn.addEventListener("click", () => {
    start.input.value = zonedNow(activeTimeZone()).clock
    applyReconciliation("start")
  })

  endNowBtn.addEventListener("click", () => {
    end.input.value = zonedNow(activeTimeZone()).clock
    applyReconciliation("end")
  })

  clearBtn.addEventListener("click", () => {
    start.input.value = ""
    end.input.value = ""
    clearInput.value = hadExistingSpan || sessionIdFor(form) ? "1" : "0"
    if (lastDriver === "end") lastDriver = null
    syncClearButton()
    renderHint("empty")
  })

  form.addEventListener(
    "submit",
    (event) => {
      const startMin = clockMinutes(start.input.value)
      const endMin = clockMinutes(end.input.value)

      if (startMin !== null && endMin !== null && endMin <= startMin) {
        event.preventDefault()
        event.stopImmediatePropagation()
        renderHint("end_before_start")
        end.input.focus()
        return
      }

      if (startMin !== null && endMin === null) {
        const durMin = parseDurationMinutes(duration.value)
        if (durMin !== null && startMin + durMin < 24 * 60) {
          end.input.value = formatClock(startMin + durMin)
        }
      }
    },
    { capture: true }
  )

  form.addEventListener("turbo:submit-end", (event) => {
    if (!event.detail?.success) return

    const id = sessionIdFor(form)
    if (id) {
      const rows = [
        document.getElementById(`time_session_${id}`),
        document.getElementById(`mobile_time_session_${id}`)
      ].filter(Boolean)

      rows.forEach((row) => {
        if (clearInput.value === "1" || (!start.input.value && !end.input.value)) {
          delete row.dataset.plusStartTime
          delete row.dataset.plusEndTime
          row.querySelector("[data-plus-span]")?.remove()
        } else if (start.input.value && end.input.value) {
          row.dataset.plusStartTime = start.input.value
          row.dataset.plusEndTime = end.input.value
        }
      })
    }

    window.dispatchEvent(new CustomEvent("zeitenplus:session-saved"))
    window.dispatchEvent(new CustomEvent("zeitenplus:active-updated"))
  })

  addStartWorkButton(form, stateHelpers)
  syncQuickChips()

  prefill(form, (loaded) => {
    if (loaded) hadExistingSpan = true
    applyReconciliation("init")
  })

  renderActiveBannerIfNeeded(form, stateHelpers)
  return true
}

export function enhanceForms() {
  enhanceSubjectDialogs()
  document.querySelectorAll(SELECTORS.form).forEach((form) => enhanceForm(form))
  document.querySelectorAll(`${SELECTORS.form}[data-${ENHANCED}="true"]`).forEach((form) => {
    form._zpApplyActiveBanner?.()
  })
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

export default class extends Controller {
  connect() {
    enhanceForms()
  }
}

if (typeof document !== "undefined") {
  document.addEventListener("turbo:load", enhanceForms)
  document.addEventListener("turbo:frame-load", enhanceForms)
  document.addEventListener("turbo:render", enhanceForms)
  document.addEventListener("turbo:submit-end", () => window.setTimeout(enhanceForms, 0))
  window.addEventListener("zeitenplus:active-state-ready", enhanceForms)
  window.addEventListener("zeitenplus:active-updated", enhanceForms)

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

  new MutationObserver((mutations) => {
    let needsScan = false
    let needsBackdropSync = false

    mutations.forEach((mutation) => {
      if (mutation.type === "childList" && mutation.addedNodes.length > 0) {
        needsScan = true
        needsBackdropSync = true
      } else if (
        mutation.type === "attributes" &&
        mutation.target instanceof Element &&
        mutation.target.dataset.zpTeDialog === "true"
      ) {
        needsBackdropSync = true
      }
    })

    if (needsBackdropSync) syncDialogBackdrop()
    if (needsScan) scheduleScan()
  }).observe(document.body, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ["class"]
  })
}
