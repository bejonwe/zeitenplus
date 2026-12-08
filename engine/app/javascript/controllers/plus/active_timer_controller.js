import { Controller } from "@hotwired/stimulus"
import {
  clockMinutes,
  elapsedMinutesSince,
  formatClock,
  formatCompactDuration,
  parseDurationMinutes,
  reconcileTimeFields,
  zonedNow
} from "zeitenplus/time_entry_math"
import { t } from "zeitenplus/time_entry_i18n"
import { ensureTimeEntryStyles } from "zeitenplus/time_entry_styles"
import { sessionIdFor, syncDialogBackdrop } from "controllers/plus/time_span_controller"

const ENDPOINT = "/api/plus/time_sessions/active"
const TICK_INTERVAL_MS = 30000
const QUICK_DURATIONS = [
  { label: "15m", value: "00:15", minutes: 15 },
  { label: "30m", value: "00:30", minutes: 30 },
  { label: "45m", value: "00:45", minutes: 45 },
  { label: "1h", value: "01:00", minutes: 60 },
  { label: "1:30", value: "01:30", minutes: 90 },
  { label: "2h", value: "02:00", minutes: 120 }
]

const state = {
  orgId: "",
  timeZone: undefined,
  sessions: [],
  bookableProjectIds: new Set(),
  loaded: false,
  inFlightOrg: null,
  generation: 0,
  pendingFinish: null
}

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content || ""
}

function subjectLabel(session) {
  if (session.ticket_number && session.ticket_title) {
    return `#${session.ticket_number} ${session.ticket_title}`
  }
  if (session.ticket_title) return session.ticket_title
  if (session.meeting_title) return session.meeting_title
  return session.project_name || ""
}

function subjectUrl(session) {
  return session.ticket_url || session.meeting_url || null
}

function findMatchingSession(ticketId, meetingId) {
  if (ticketId) {
    return state.sessions.find((s) => s.ticket_id === ticketId) || null
  }
  if (meetingId) {
    return state.sessions.find((s) => s.meeting_id === meetingId) || null
  }
  return null
}

function exposeSharedApi() {
  window.__zeitenplusActive = {
    get orgId() {
      return state.orgId
    },
    get timeZone() {
      return state.timeZone
    },
    get sessions() {
      return state.sessions
    },
    getSessionForSubject(ticketId, meetingId) {
      return findMatchingSession(ticketId, meetingId)
    },
    consumePendingFinish(ticketId, meetingId) {
      const pending = state.pendingFinish
      if (!pending) return null
      const matchesTicket = ticketId && pending.ticketId === ticketId
      const matchesMeeting = meetingId && pending.meetingId === meetingId
      if (!matchesTicket && !matchesMeeting) return null

      state.pendingFinish = null
      return pending.activeSession
    },
    discardSession(id) {
      return discardActiveSession(id)
    },
    openFinishModal(session) {
      openFinishModal(session)
    }
  }
}

async function fetchActiveState(force = false) {
  const orgId = organisationId()
  if (!orgId) {
    state.orgId = ""
    state.sessions = []
    state.bookableProjectIds = new Set()
    state.loaded = false
    exposeSharedApi()
    renderAllSurfaces()
    return
  }

  if (!force && state.loaded && state.orgId === orgId) {
    renderAllSurfaces()
    return
  }

  if (state.inFlightOrg === orgId && !force) return

  const gen = ++state.generation
  state.inFlightOrg = orgId

  const url = new URL(ENDPOINT, window.location.origin)
  url.searchParams.set("organisation_id", orgId)

  try {
    const response = await fetch(url, {
      headers: { Accept: "application/json" },
      credentials: "same-origin"
    })
    if (!response.ok || gen !== state.generation) return

    const data = await response.json()
    if (gen !== state.generation) return

    state.orgId = orgId
    state.timeZone = data.time_zone || undefined
    state.sessions = Array.isArray(data.active_time_sessions) ? data.active_time_sessions : []
    state.bookableProjectIds = new Set(Array.isArray(data.bookable_project_ids) ? data.bookable_project_ids : [])
    state.loaded = true
    exposeSharedApi()
    renderAllSurfaces()
    window.dispatchEvent(new CustomEvent("zeitenplus:active-state-ready"))
  } catch {
    // Non-blocking: core UI remains unaffected if lookup fails.
  } finally {
    if (state.inFlightOrg === orgId) state.inFlightOrg = null
  }
}

async function createActiveSession(payload) {
  const orgId = organisationId()
  if (!orgId) return null

  const url = new URL(ENDPOINT, window.location.origin)
  url.searchParams.set("organisation_id", orgId)

  const response = await fetch(url, {
    method: "POST",
    credentials: "same-origin",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
      "X-CSRF-Token": csrfToken()
    },
    body: JSON.stringify(payload)
  })
  if (!response.ok) return null

  const data = await response.json()
  if (data?.active_time_session) {
    state.generation += 1
    state.sessions = [
      data.active_time_session,
      ...state.sessions.filter((s) => s.id !== data.active_time_session.id)
    ]
    exposeSharedApi()
    renderAllSurfaces()
    window.dispatchEvent(new CustomEvent("zeitenplus:active-state-ready"))
  }
  return data?.active_time_session || null
}

async function discardActiveSession(id) {
  const orgId = organisationId()
  if (!orgId || !id) return false

  const url = new URL(`${ENDPOINT}/${encodeURIComponent(id)}`, window.location.origin)
  url.searchParams.set("organisation_id", orgId)

  const response = await fetch(url, {
    method: "DELETE",
    credentials: "same-origin",
    headers: {
      Accept: "application/json",
      "X-CSRF-Token": csrfToken()
    }
  })

  if (!response.ok) return false

  state.generation += 1
  state.sessions = state.sessions.filter((s) => s.id !== id)
  exposeSharedApi()
  renderAllSurfaces()
  window.dispatchEvent(new CustomEvent("zeitenplus:active-state-ready"))
  return true
}

function openSubjectDialogWithActive(chip, frame, baseSrc, activeSession, ticketId, meetingId) {
  const panel = frame.closest('[data-neo-inline-popover-target="panel"]')
  if (!panel) {
    openFinishModal(activeSession)
    return
  }

  state.pendingFinish = { activeSession, ticketId, meetingId }
  const form = frame.querySelector('[data-controller~="time-session-form"]')

  if (form && !sessionIdFor(form)) {
    panel.classList.remove("hidden")
    syncDialogBackdrop()
    form._zpApplyActiveBanner?.()
  } else if (form && sessionIdFor(form)) {
    panel.classList.remove("hidden")
    syncDialogBackdrop()
    if (frame.getAttribute("src") === baseSrc) frame.reload()
    else frame.setAttribute("src", baseSrc)
  } else {
    frame.loading = "eager"
    panel.classList.remove("hidden")
    syncDialogBackdrop()
  }
}

function parseProjectTicketFromUrl(rawUrl) {
  if (!rawUrl) return null
  try {
    const url = new URL(rawUrl, window.location.origin)
    const match = url.pathname.match(/\/projects\/([^/?#]+)\/tickets\/([^/?#]+)/)
    if (!match) return null
    return {
      projectId: decodeURIComponent(match[1]),
      ticketId: decodeURIComponent(match[2])
    }
  } catch {
    return null
  }
}

function renderMountControl(mount, active, { projectId, ticketId, meetingId, onStop }) {
  if (active) {
    const elapsed = elapsedMinutesSince(active.occurred_on, active.start_time, state.timeZone)
    const renderKey = `active:${active.id}:${active.start_time}:${elapsed}`
    if (mount.dataset.zpRenderKey === renderKey) return
    mount.dataset.zpRenderKey = renderKey

    mount.innerHTML = ""
    const pill = document.createElement("button")
    pill.type = "button"
    pill.className = "zp-te-timer-pill"
    pill.dataset.activeTimeSessionId = active.id
    pill.title = t("runningSince", { time: active.start_time })

    const dot = document.createElement("span")
    dot.className = "zp-te-pulse-dot"
    dot.setAttribute("aria-hidden", "true")

    const text = document.createElement("span")
    text.textContent = `${t("sinceShort", { time: active.start_time })} (${formatCompactDuration(elapsed)})`

    const stop = document.createElement("span")
    stop.className = "zp-te-timer-pill-stop"
    stop.textContent = t("stopLabel")

    pill.append(dot, text, stop)
    pill.addEventListener("click", (event) => {
      event.preventDefault()
      event.stopPropagation()
      onStop(active)
    })
    mount.appendChild(pill)
  } else {
    const renderKey = `idle:${projectId}:${ticketId || meetingId}`
    if (mount.dataset.zpRenderKey === renderKey) return
    mount.dataset.zpRenderKey = renderKey

    mount.innerHTML = ""
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "zp-te-timer-trigger"
    btn.title = t("startWork")
    btn.setAttribute("aria-label", t("startWork"))
    btn.innerHTML = `<i class="bi bi-play-fill" aria-hidden="true"></i><span>${t("startWork")}</span>`
    btn.addEventListener("click", async (event) => {
      event.preventDefault()
      event.stopPropagation()
      btn.disabled = true
      await createActiveSession({
        project_id: projectId,
        ticket_id: ticketId || undefined,
        meeting_id: meetingId || undefined
      })
      btn.disabled = false
    })
    mount.appendChild(btn)
  }
}

function renderHeaderTriggers() {
  if (!state.loaded) return

  document.querySelectorAll('[class*="js-time-chip-"]').forEach((chip) => {
    const frame = chip.querySelector('turbo-frame[id^="subject_time_popover_"]')
    if (!frame) return

    if (!chip.dataset.zpBasePopoverSrc) {
      const rawSrc = frame.getAttribute("src") || ""
      if (rawSrc) {
        try {
          const parsed = new URL(rawSrc, window.location.origin)
          parsed.searchParams.delete("edit")
          chip.dataset.zpBasePopoverSrc = `${parsed.pathname}${parsed.search}`
        } catch {
          chip.dataset.zpBasePopoverSrc = rawSrc
        }
      }
    }

    const baseSrc = chip.dataset.zpBasePopoverSrc || frame.getAttribute("src") || ""
    let projectId = ""
    let ticketId = ""
    let meetingId = ""
    try {
      const url = new URL(baseSrc, window.location.origin)
      projectId = url.searchParams.get("project_id") || ""
      ticketId = url.searchParams.get("ticket_id") || ""
      meetingId = url.searchParams.get("meeting_id") || ""
    } catch {
      return
    }

    if (!projectId || (!ticketId && !meetingId)) return

    const existingMount =
      chip.nextElementSibling?.classList.contains("zp-te-timer-mount") ? chip.nextElementSibling : null

    if (!state.bookableProjectIds.has(projectId)) {
      existingMount?.remove()
      return
    }

    let mount = existingMount
    if (!mount) {
      mount = document.createElement("span")
      mount.className = "zp-te-timer-mount"
      chip.insertAdjacentElement("afterend", mount)
    }

    const active = findMatchingSession(ticketId, meetingId)
    renderMountControl(mount, active, {
      projectId,
      ticketId,
      meetingId,
      onStop: (session) => openSubjectDialogWithActive(chip, frame, baseSrc, session, ticketId, meetingId)
    })
  })

  // Fallback for ticket headers when time display is disabled ("off")
  const header = document.getElementById("ticket-header")
  if (!header) return

  if (header.querySelector('[class*="js-time-chip-"]')) {
    header.querySelector(".zp-te-timer-mount--fallback")?.remove()
    return
  }

  const fallbackUrl =
    header.dataset.moveTicketModalPreflightUrl ||
    header.querySelector('a[href*="/projects/"][href*="/tickets/"]')?.getAttribute("href") ||
    window.location.pathname
  const parsed = parseProjectTicketFromUrl(fallbackUrl)
  const existingFallback = header.querySelector(".zp-te-timer-mount--fallback")

  if (!parsed || !state.bookableProjectIds.has(parsed.projectId)) {
    existingFallback?.remove()
    return
  }

  const hostRow =
    header.querySelector(".mt-2.flex.flex-wrap") ||
    header.querySelector("h2, h1")?.parentElement ||
    header
  let mount = existingFallback
  if (!mount) {
    mount = document.createElement("span")
    mount.className = "zp-te-timer-mount zp-te-timer-mount--fallback"
    hostRow.appendChild(mount)
  }

  const active = findMatchingSession(parsed.ticketId, null)
  renderMountControl(mount, active, {
    projectId: parsed.projectId,
    ticketId: parsed.ticketId,
    meetingId: "",
    onStop: (session) => openFinishModal(session)
  })
}

function mountTicketRowAction(mountContainer, mountClass, projectId, ticketId, insertFn) {
  if (!mountContainer) return

  const existingMount = mountContainer.querySelector(":scope > .zp-te-ticket-list-mount")
  if (!state.loaded || !projectId || !ticketId || !state.bookableProjectIds.has(projectId)) {
    existingMount?.remove()
    return
  }

  let mount = existingMount
  if (!mount) {
    mount = document.createElement("span")
    mount.className = `zp-te-ticket-list-mount ${mountClass}`
    insertFn(mount)
  }

  const active = findMatchingSession(ticketId, null)
  if (active) {
    const elapsed = elapsedMinutesSince(active.occurred_on, active.start_time, state.timeZone)
    const renderKey = `active:${active.id}:${active.start_time}:${elapsed}`
    if (mount.dataset.zpRenderKey === renderKey) return
    mount.dataset.zpRenderKey = renderKey

    mount.innerHTML = ""
    const pill = document.createElement("button")
    pill.type = "button"
    pill.className = "zp-te-row-running-pill"
    pill.dataset.ticketId = ticketId
    pill.dataset.activeTimeSessionId = active.id
    const tip = `${t("runningSince", { time: active.start_time })} · ${t("stopLabel")}`
    pill.title = tip
    pill.setAttribute("aria-label", tip)

    const dot = document.createElement("span")
    dot.className = "zp-te-pulse-dot"
    dot.setAttribute("aria-hidden", "true")

    const label = document.createElement("span")
    label.textContent = formatCompactDuration(elapsed)

    pill.append(dot, label)
    pill.addEventListener("click", (event) => {
      event.preventDefault()
      event.stopPropagation()
      openFinishModal(active)
    })
    mount.appendChild(pill)
  } else {
    const renderKey = `idle:${projectId}:${ticketId}`
    if (mount.dataset.zpRenderKey === renderKey) return
    mount.dataset.zpRenderKey = renderKey

    mount.innerHTML = ""
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "zp-te-row-start-btn"
    btn.dataset.ticketId = ticketId
    btn.title = t("startWork")
    btn.setAttribute("aria-label", t("startWork"))
    btn.innerHTML = '<i class="bi bi-play-fill" aria-hidden="true"></i>'
    btn.addEventListener("click", async (event) => {
      event.preventDefault()
      event.stopPropagation()
      btn.disabled = true
      await createActiveSession({
        project_id: projectId,
        ticket_id: ticketId
      })
      btn.disabled = false
    })
    mount.appendChild(btn)
  }
}

function renderTicketListButtons() {
  if (!state.loaded) return

  // 1. Desktop ticket table rows
  document.querySelectorAll("tr.ticket-row[data-ticket-id]").forEach((row) => {
    const parsed = parseProjectTicketFromUrl(row.dataset.listRowUrlValue || row.dataset.href)
    const ticketId = parsed?.ticketId || row.dataset.ticketId
    const titleWrap = row.querySelector('td[data-column="title"] h5')?.parentElement
    if (!titleWrap || !parsed?.projectId) return

    mountTicketRowAction(titleWrap, "zp-te-ticket-list-mount--row", parsed.projectId, ticketId, (mount) => {
      titleWrap.appendChild(mount)
    })
  })

  // 2. Kanban board cards
  document.querySelectorAll(".kanban-card[data-ticket-id]").forEach((card) => {
    const parsed = parseProjectTicketFromUrl(card.dataset.listRowUrlValue)
    const ticketId = parsed?.ticketId || card.dataset.ticketId
    const topRight = card.firstElementChild?.lastElementChild
    if (!topRight || !parsed?.projectId) return

    mountTicketRowAction(topRight, "zp-te-ticket-list-mount--card", parsed.projectId, ticketId, (mount) => {
      topRight.appendChild(mount)
    })
  })

  // 3. Mobile ticket list rows
  document.querySelectorAll("li.mobile-ticket-row[data-ticket-id]").forEach((row) => {
    const parsed = parseProjectTicketFromUrl(row.querySelector("a.mobile-ticket-title")?.getAttribute("href"))
    const ticketId = parsed?.ticketId || row.dataset.ticketId
    if (!parsed?.projectId) return

    mountTicketRowAction(row, "zp-te-ticket-list-mount--mobile", parsed.projectId, ticketId, (mount) => {
      row.appendChild(mount)
    })
  })

  // 4. Overview "Meine offenen Tickets" widget rows
  document.querySelectorAll('main ul.divide-y > li > a[href*="/projects/"][href*="/tickets/"]').forEach((link) => {
    if (link.closest("#sidebar, tr.ticket-row, .kanban-card, li.mobile-ticket-row")) return

    let parsed = null
    try {
      const url = new URL(link.getAttribute("href") || "", window.location.origin)
      const match = url.pathname.match(/\/org\/[^/]+\/projects\/([^/?#]+)\/tickets\/([^/?#]+)$/)
      if (match) {
        parsed = {
          projectId: decodeURIComponent(match[1]),
          ticketId: decodeURIComponent(match[2])
        }
      }
    } catch {
      return
    }
    if (!parsed) return

    const li = link.parentElement
    if (!li) return
    li.classList.add("zp-te-overview-ticket-item")

    mountTicketRowAction(li, "zp-te-ticket-list-mount--overview", parsed.projectId, parsed.ticketId, (mount) => {
      link.insertAdjacentElement("afterend", mount)
    })
  })
}

function renderSidebarTray() {
  const sidebar = document.getElementById("sidebar")
  if (!sidebar) return

  const existing = sidebar.querySelector(".zp-te-sidebar-tray")
  if (!state.loaded || state.sessions.length === 0) {
    existing?.remove()
    return
  }

  const covered = sidebar.querySelector('[data-sidebar-layer-target="covered"]')
  const bottomSection = covered?.querySelector(":scope > .flex-shrink-0.border-t")
  if (!covered || !bottomSection) return

  const tray = existing || document.createElement("div")
  tray.className = "zp-te-sidebar-tray"
  tray.innerHTML = ""

  state.sessions.forEach((session) => {
    const elapsed = elapsedMinutesSince(session.occurred_on, session.start_time, state.timeZone)
    const card = document.createElement("div")
    card.className = "zp-te-sidebar-card"
    card.dataset.activeTimeSessionId = session.id

    const top = document.createElement("div")
    top.className = "zp-te-sidebar-top"

    const since = document.createElement("span")
    since.className = "zp-te-sidebar-since"
    const dot = document.createElement("span")
    dot.className = "zp-te-pulse-dot"
    dot.setAttribute("aria-hidden", "true")
    const sinceText = document.createElement("span")
    sinceText.textContent = t("sinceShort", { time: session.start_time })
    since.append(dot, sinceText)

    const elapsedEl = document.createElement("span")
    elapsedEl.className = "zp-te-sidebar-elapsed"
    elapsedEl.textContent = formatCompactDuration(elapsed)
    top.append(since, elapsedEl)

    const label = subjectLabel(session)
    const href = subjectUrl(session)
    const titleEl = document.createElement(href ? "a" : "span")
    titleEl.className = "zp-te-sidebar-link"
    titleEl.textContent = label
    titleEl.title = label
    if (href) {
      titleEl.setAttribute("href", href)
      titleEl.dataset.turboFrame = "_top"
    }

    const actions = document.createElement("div")
    actions.className = "zp-te-sidebar-actions"

    const stopBtn = document.createElement("button")
    stopBtn.type = "button"
    stopBtn.className = "zp-te-sidebar-btn zp-te-sidebar-btn--stop"
    stopBtn.textContent = t("stopLabel")
    stopBtn.addEventListener("click", (event) => {
      event.preventDefault()
      event.stopPropagation()
      openFinishModal(session)
    })

    const discardBtn = document.createElement("button")
    discardBtn.type = "button"
    discardBtn.className = "zp-te-sidebar-btn zp-te-sidebar-btn--discard"
    discardBtn.title = t("discardLabel")
    discardBtn.setAttribute("aria-label", t("discardLabel"))
    discardBtn.innerHTML = '<i class="bi bi-x-lg" aria-hidden="true"></i>'
    discardBtn.addEventListener("click", async (event) => {
      event.preventDefault()
      event.stopPropagation()
      discardBtn.disabled = true
      await discardActiveSession(session.id)
    })

    actions.append(stopBtn, discardBtn)
    card.append(top, titleEl, actions)
    tray.appendChild(card)
  })

  if (!existing) {
    covered.insertBefore(tray, bottomSection)
  }
}

function renderWorklogSlot() {
  const slot = document.querySelector('[data-zp-active-slot="worklog"]')
  if (!slot) return

  if (!state.loaded || state.sessions.length === 0) {
    slot.innerHTML = ""
    slot.hidden = true
    return
  }

  slot.hidden = false
  slot.innerHTML = ""

  state.sessions.forEach((session) => {
    const elapsed = elapsedMinutesSince(session.occurred_on, session.start_time, state.timeZone)
    const banner = document.createElement("div")
    banner.className = "zp-te-active-banner"
    banner.dataset.activeTimeSessionId = session.id

    const head = document.createElement("div")
    head.className = "zp-te-active-banner-head"

    const dot = document.createElement("span")
    dot.className = "zp-te-pulse-dot"
    dot.setAttribute("aria-hidden", "true")

    const label = subjectLabel(session)
    const href = subjectUrl(session)
    const subjectEl = document.createElement(href ? "a" : "span")
    subjectEl.textContent = label
    if (href) {
      subjectEl.setAttribute("href", href)
      subjectEl.dataset.turboFrame = "_top"
      subjectEl.style.color = "inherit"
      subjectEl.style.textDecoration = "underline"
    }

    const meta = document.createElement("span")
    meta.className = "zp-te-active-banner-meta"
    meta.textContent = `${t("sinceShort", { time: session.start_time })} (${formatCompactDuration(elapsed)})`

    head.append(dot, subjectEl, meta)

    const actions = document.createElement("div")
    actions.className = "zp-te-active-banner-actions"

    const finishBtn = document.createElement("button")
    finishBtn.type = "button"
    finishBtn.className = "zp-te-active-btn zp-te-active-btn--primary"
    finishBtn.textContent = t("stopAndBook")
    finishBtn.addEventListener("click", () => openFinishModal(session))

    const discardBtn = document.createElement("button")
    discardBtn.type = "button"
    discardBtn.className = "zp-te-active-btn zp-te-active-btn--ghost"
    discardBtn.textContent = t("discardLabel")
    discardBtn.addEventListener("click", async () => {
      discardBtn.disabled = true
      await discardActiveSession(session.id)
    })

    actions.append(finishBtn, discardBtn)
    banner.append(head, actions)
    slot.appendChild(banner)
  })
}

function openFinishModal(session) {
  ensureTimeEntryStyles()
  document.querySelectorAll(".zp-te-finish-backdrop").forEach((el) => el.remove())

  const backdrop = document.createElement("div")
  backdrop.className = "zp-te-finish-backdrop"
  backdrop.setAttribute("data-owns-escape", "")
  backdrop.dataset.activeTimeSessionId = session.id

  const modal = document.createElement("div")
  modal.className = "zp-te-finish-modal"
  modal.setAttribute("role", "dialog")
  modal.setAttribute("aria-modal", "true")

  const header = document.createElement("div")
  header.className = "zp-te-finish-header"

  const titleBox = document.createElement("div")
  const title = document.createElement("h3")
  title.className = "zp-te-finish-title"
  title.textContent = t("finishTitle")
  const subjectSub = document.createElement("p")
  subjectSub.className = "zp-te-finish-subject"
  const subj = subjectLabel(session)
  subjectSub.textContent = session.project_name && subj !== session.project_name
    ? `${subj} · ${session.project_name}`
    : subj
  titleBox.append(title, subjectSub)

  const closeBtn = document.createElement("button")
  closeBtn.type = "button"
  closeBtn.className = "zp-te-close-btn"
  closeBtn.title = t("close")
  closeBtn.setAttribute("aria-label", t("close"))
  closeBtn.innerHTML = '<i class="bi bi-x-lg" aria-hidden="true"></i>'
  header.append(titleBox, closeBtn)

  const form = document.createElement("form")
  form.className = "zp-te-finish-body"

  // Primary row: Date + Duration
  const primaryRow = document.createElement("div")
  primaryRow.className = "zp-te-primary-row"

  const dateField = document.createElement("div")
  dateField.className = "zp-te-field"
  const dateLabel = document.createElement("label")
  dateLabel.className = "zp-te-label"
  dateLabel.htmlFor = "zp_finish_occurred_on"
  dateLabel.textContent = t("date")
  const dateInput = document.createElement("input")
  dateInput.type = "date"
  dateInput.id = "zp_finish_occurred_on"
  dateInput.name = "occurred_on"
  dateInput.className = "zp-te-input"
  dateInput.value = session.occurred_on || zonedNow(state.timeZone).isoDate
  dateField.append(dateLabel, dateInput)

  const durField = document.createElement("div")
  durField.className = "zp-te-field"
  const durLabel = document.createElement("label")
  durLabel.className = "zp-te-label"
  durLabel.htmlFor = "zp_finish_duration"
  durLabel.textContent = t("duration")
  const durWrap = document.createElement("div")
  durWrap.className = "zp-te-duration-wrap"
  const durInput = document.createElement("input")
  durInput.type = "text"
  durInput.id = "zp_finish_duration"
  durInput.name = "duration_string"
  durInput.className = "zp-te-input"
  durInput.placeholder = "0:30"
  const durUnit = document.createElement("span")
  durUnit.className = "zp-te-duration-unit"
  durUnit.textContent = "h"
  durWrap.append(durInput, durUnit)
  durField.append(durLabel, durWrap)
  primaryRow.append(dateField, durField)

  // Quick duration chips
  const chipsRow = document.createElement("div")
  chipsRow.className = "zp-te-quick-chips"
  const chipButtons = QUICK_DURATIONS.map((preset) => {
    const btn = document.createElement("button")
    btn.type = "button"
    btn.className = "zp-te-chip"
    btn.textContent = preset.label
    btn.dataset.minutes = String(preset.minutes)
    btn.addEventListener("click", () => {
      durInput.value = preset.value
      applyReconciliation("duration")
    })
    chipsRow.appendChild(btn)
    return btn
  })

  // Start & End range well
  const spanBox = document.createElement("div")
  spanBox.className = "zp-te-span-box"
  const spanGrid = document.createElement("div")
  spanGrid.className = "zp-te-span-grid"

  const startField = document.createElement("div")
  startField.className = "zp-te-field"
  const startLabelRow = document.createElement("div")
  startLabelRow.className = "zp-te-label-row"
  const startLabel = document.createElement("label")
  startLabel.className = "zp-te-label"
  startLabel.htmlFor = "zp_finish_start_time"
  startLabel.textContent = t("start")
  const startNowBtn = document.createElement("button")
  startNowBtn.type = "button"
  startNowBtn.className = "zp-te-now-btn"
  startNowBtn.textContent = t("now")
  startLabelRow.append(startLabel, startNowBtn)
  const startInput = document.createElement("input")
  startInput.type = "time"
  startInput.id = "zp_finish_start_time"
  startInput.name = "start_time"
  startInput.className = "zp-te-input"
  startInput.value = session.start_time || ""
  startField.append(startLabelRow, startInput)

  const sep = document.createElement("span")
  sep.className = "zp-te-span-sep"
  sep.setAttribute("aria-hidden", "true")
  sep.textContent = "–"

  const endField = document.createElement("div")
  endField.className = "zp-te-field"
  const endLabelRow = document.createElement("div")
  endLabelRow.className = "zp-te-label-row"
  const endLabel = document.createElement("label")
  endLabel.className = "zp-te-label"
  endLabel.htmlFor = "zp_finish_end_time"
  endLabel.textContent = t("end")
  const endActions = document.createElement("span")
  endActions.className = "zp-te-end-actions"
  const endNowBtn = document.createElement("button")
  endNowBtn.type = "button"
  endNowBtn.className = "zp-te-now-btn"
  endNowBtn.textContent = t("now")
  const clearBtn = document.createElement("button")
  clearBtn.type = "button"
  clearBtn.className = "zp-te-clear-btn"
  clearBtn.title = t("clearTime")
  clearBtn.setAttribute("aria-label", t("clearTime"))
  clearBtn.innerHTML = '<i class="bi bi-x-lg" aria-hidden="true"></i>'
  endActions.append(endNowBtn, clearBtn)
  endLabelRow.append(endLabel, endActions)
  const endInput = document.createElement("input")
  endInput.type = "time"
  endInput.id = "zp_finish_end_time"
  endInput.name = "end_time"
  endInput.className = "zp-te-input"
  endField.append(endLabelRow, endInput)

  spanGrid.append(startField, sep, endField)

  const hint = document.createElement("div")
  hint.className = "zp-te-hint"
  hint.textContent = t("hintDefault")
  spanBox.append(spanGrid, hint)

  // Description & Tags
  const descWrap = document.createElement("div")
  descWrap.className = "zp-te-desc-wrap"
  const descLabel = document.createElement("label")
  descLabel.className = "zp-te-label"
  descLabel.htmlFor = "zp_finish_description"
  descLabel.textContent = t("description")
  const descInput = document.createElement("input")
  descInput.type = "text"
  descInput.id = "zp_finish_description"
  descInput.name = "description"
  descInput.className = "zp-te-input zp-te-input--text"
  descInput.placeholder = t("descriptionPlaceholder")
  descInput.value = session.description || ""
  descWrap.append(descLabel, descInput)

  const tagWrap = document.createElement("div")
  tagWrap.className = "zp-te-desc-wrap"
  const tagLabel = document.createElement("label")
  tagLabel.className = "zp-te-label"
  tagLabel.htmlFor = "zp_finish_tags"
  tagLabel.textContent = t("tags")
  const tagInput = document.createElement("input")
  tagInput.type = "text"
  tagInput.id = "zp_finish_tags"
  tagInput.name = "tag_list"
  tagInput.className = "zp-te-input zp-te-input--text"
  tagInput.placeholder = t("tagsPlaceholder")
  tagInput.value = session.tag_list || ""
  tagWrap.append(tagLabel, tagInput)

  const errorBox = document.createElement("div")
  errorBox.className = "zp-te-finish-error"
  errorBox.hidden = true

  const footer = document.createElement("div")
  footer.className = "zp-te-finish-footer"
  const submitBtn = document.createElement("button")
  submitBtn.type = "submit"
  submitBtn.className = "zp-te-finish-submit"
  submitBtn.textContent = t("saveLabel")
  const cancelBtn = document.createElement("button")
  cancelBtn.type = "button"
  cancelBtn.className = "zp-te-finish-cancel"
  cancelBtn.textContent = t("cancelLabel")
  footer.append(submitBtn, cancelBtn)

  form.append(primaryRow, chipsRow, spanBox, descWrap, tagWrap, errorBox, footer)
  modal.append(header, form)
  backdrop.appendChild(modal)
  document.body.appendChild(backdrop)

  let lastDriver = null

  const syncChips = () => {
    const minutes = parseDurationMinutes(durInput.value)
    chipButtons.forEach((btn) => {
      btn.classList.toggle("zp-te-chip--active", Number(btn.dataset.minutes) === minutes)
    })
  }

  const syncClear = () => {
    clearBtn.hidden = !startInput.value && !endInput.value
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
    } else if (status === "valid" && startInput.value && endInput.value && durInput.value) {
      hint.classList.add("zp-te-hint--ok")
      hint.textContent = t("hintValidSpan", {
        start: startInput.value,
        end: endInput.value,
        duration: durInput.value
      })
    } else {
      hint.textContent = t("hintDefault")
    }
  }

  const applyReconciliation = (changed) => {
    const result = reconcileTimeFields({
      changed,
      start: startInput.value,
      end: endInput.value,
      duration: durInput.value,
      lastDriver
    })
    lastDriver = result.lastDriver
    if (startInput.value !== result.start) startInput.value = result.start
    if (endInput.value !== result.end) endInput.value = result.end
    if (changed !== "duration" && durInput.value !== result.duration) {
      durInput.value = result.duration
    }
    syncChips()
    syncClear()
    renderHint(result.status)
    return result
  }

  // Prefill end & duration if stopped later on the same day.
  const now = zonedNow(state.timeZone)
  const startMin = clockMinutes(session.start_time)
  if (session.occurred_on === now.isoDate && startMin !== null && now.minutes > startMin) {
    endInput.value = now.clock
    applyReconciliation("end")
  } else {
    applyReconciliation("init")
  }

  startInput.addEventListener("input", () => applyReconciliation("start"))
  startInput.addEventListener("change", () => applyReconciliation("start"))
  endInput.addEventListener("input", () => applyReconciliation("end"))
  endInput.addEventListener("change", () => applyReconciliation("end"))
  durInput.addEventListener("input", () => applyReconciliation("duration"))
  durInput.addEventListener("change", () => applyReconciliation("duration"))

  startNowBtn.addEventListener("click", () => {
    startInput.value = zonedNow(state.timeZone).clock
    applyReconciliation("start")
  })

  endNowBtn.addEventListener("click", () => {
    endInput.value = zonedNow(state.timeZone).clock
    applyReconciliation("end")
  })

  clearBtn.addEventListener("click", () => {
    startInput.value = ""
    endInput.value = ""
    if (lastDriver === "end") lastDriver = null
    syncClear()
    renderHint("empty")
  })

  const closeModal = () => {
    document.removeEventListener("keydown", onEscape)
    backdrop.remove()
  }

  const onEscape = (event) => {
    if (event.key === "Escape") {
      event.preventDefault()
      closeModal()
    }
  }

  document.addEventListener("keydown", onEscape)
  closeBtn.addEventListener("click", closeModal)
  cancelBtn.addEventListener("click", closeModal)
  backdrop.addEventListener("click", (event) => {
    if (event.target === backdrop) closeModal()
  })

  form.addEventListener("submit", async (event) => {
    event.preventDefault()
    errorBox.hidden = true

    const startMinVal = clockMinutes(startInput.value)
    const endMinVal = clockMinutes(endInput.value)
    if (startMinVal !== null && endMinVal !== null && endMinVal <= startMinVal) {
      renderHint("end_before_start")
      endInput.focus()
      return
    }

    const durMinVal = parseDurationMinutes(durInput.value)
    if (!durMinVal && (startMinVal === null || endMinVal === null)) {
      errorBox.textContent = t("durationRequired")
      errorBox.hidden = false
      durInput.focus()
      return
    }

    if (startMinVal !== null && endMinVal === null && durMinVal && startMinVal + durMinVal < 24 * 60) {
      endInput.value = formatClock(startMinVal + durMinVal)
    }

    submitBtn.disabled = true
    submitBtn.textContent = t("savingLabel")

    const orgId = organisationId()
    const url = new URL(`${ENDPOINT}/${encodeURIComponent(session.id)}/finish`, window.location.origin)
    url.searchParams.set("organisation_id", orgId)

    try {
      const response = await fetch(url, {
        method: "POST",
        credentials: "same-origin",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          "X-CSRF-Token": csrfToken()
        },
        body: JSON.stringify({
          occurred_on: dateInput.value,
          duration_string: durInput.value,
          start_time: startInput.value,
          end_time: endInput.value,
          description: descInput.value,
          tag_list: tagInput.value
        })
      })

      const data = await response.json().catch(() => ({}))
      if (!response.ok) {
        const msg = Array.isArray(data.errors) && data.errors.length > 0
          ? data.errors.join(", ")
          : (data.error || t("genericError"))
        errorBox.textContent = msg
        errorBox.hidden = false
        submitBtn.disabled = false
        submitBtn.textContent = t("saveLabel")
        return
      }

      closeModal()
      state.generation += 1
      state.sessions = state.sessions.filter((s) => s.id !== session.id)
      exposeSharedApi()
      renderAllSurfaces()
      window.dispatchEvent(new CustomEvent("zeitenplus:active-updated"))
      window.dispatchEvent(new CustomEvent("zeitenplus:session-saved"))

      const shouldRefreshPage =
        /\/(?:zeiten-plus|time-tracking|tickets|meetings)/.test(window.location.pathname) ||
        (session.ticket_id && window.location.href.includes(session.ticket_id))

      if (shouldRefreshPage) {
        if (window.Turbo?.visit) {
          window.Turbo.visit(window.location.href, { action: "replace" })
        } else {
          window.location.reload()
        }
      }
    } catch {
      errorBox.textContent = t("genericError")
      errorBox.hidden = false
      submitBtn.disabled = false
      submitBtn.textContent = t("saveLabel")
    }
  })

  if (!durInput.value) durInput.focus()
  else submitBtn.focus()
}

function renderAllSurfaces() {
  ensureTimeEntryStyles()
  renderHeaderTriggers()
  renderTicketListButtons()
  renderSidebarTray()
  renderWorklogSlot()
}

let scanQueued = false
function scheduleRender() {
  if (scanQueued) return
  scanQueued = true
  window.setTimeout(() => {
    scanQueued = false
    renderAllSurfaces()
  }, 50)
}

function refresh() {
  ensureTimeEntryStyles()
  exposeSharedApi()
  fetchActiveState(true)
}

export default class extends Controller {
  connect() {
    refresh()
  }
}

if (typeof document !== "undefined") {
  exposeSharedApi()

  document.addEventListener("turbo:load", refresh)
  document.addEventListener("turbo:frame-load", () => {
    if (!state.loaded) fetchActiveState(false)
    else renderAllSurfaces()
  })
  document.addEventListener("turbo:render", () => {
    if (!state.loaded) fetchActiveState(false)
    else renderAllSurfaces()
  })
  document.addEventListener("turbo:before-cache", () => {
    document.querySelectorAll(".zp-te-finish-backdrop").forEach((el) => el.remove())
  })

  window.addEventListener("zeitenplus:active-updated", () => fetchActiveState(true))
  window.addEventListener("zeitenplus:session-saved", () => fetchActiveState(true))

  if (!window.__zeitenplusActiveInterval) {
    window.__zeitenplusActiveInterval = window.setInterval(renderAllSurfaces, TICK_INTERVAL_MS)
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", () => {
      refresh()
      observe()
    })
  } else {
    refresh()
    observe()
  }
}

function observe() {
  if (!document.body || document.body.dataset.plusActiveTimerObserver === "true") return
  document.body.dataset.plusActiveTimerObserver = "true"

  new MutationObserver((mutations) => {
    const hasRelevantAdd = mutations.some(
      (m) => m.type === "childList" && m.addedNodes.length > 0 &&
        !(m.target instanceof Element && m.target.closest(".zp-te-sidebar-tray, .zp-te-worklog-active-slot, .zp-te-timer-mount, .zp-te-ticket-list-mount"))
    )
    if (hasRelevantAdd) scheduleRender()
  }).observe(document.body, { childList: true, subtree: true })
}
