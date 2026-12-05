import { Controller } from "@hotwired/stimulus"

// Tier B DOM navigation injection for Zeiten+ (/org/:organisation_id/zeiten-plus).
// Keeps upstream core views/helpers untouched while inserting the Zeiten+ entry
// into the desktop sidebar, the core Times area subnav, and the mobile "More" menu.
export const SELECTORS = {
  sidebar: "#sidebar",
  sidebarTimesLink: '#sidebar a[href$="/time-tracking"]',
  subnavList: 'nav ul[data-controller="tab-strip"]',
  mobileMoreContainer: ".mobile-destination",
  mobileMoreTimesLink: '.mobile-destination ul.mobile-menu-list a[href*="/time-tracking"]',
  injectedItem: '[data-plus-nav-item="worklog"]'
}

const ITEM_MARKER = "worklog"
const LABEL = "Zeiten+"
const SIDEBAR_ROW_CLASS =
  "sidebar-row flex items-center gap-2 text-sm cursor-pointer rounded transition-colors px-4 py-2"
const SUBNAV_INACTIVE_CLASS =
  "inline-block border-b-2 pb-3 pt-1 text-sm whitespace-nowrap transition-colors border-transparent text-cream-600 font-medium hover:text-cream-900 hover:border-cream-400"

function organisationId() {
  const parts = window.location.pathname.split("/")
  const index = parts.indexOf("org")
  return index !== -1 && parts.length > index + 1 ? parts[index + 1] : ""
}

function isWorklogPath(pathname = window.location.pathname) {
  return /\/org\/[^/]+\/zeiten-plus\/?$/.test(pathname)
}

function hasPathLink(container, targetPath) {
  return Array.from(container.querySelectorAll("a[href]")).some(
    (link) => link.getAttribute("href") === targetPath
  )
}

function syncSidebarActiveState(item, worklogPath, active) {
  const link = item.querySelector("a")
  if (!link) return

  if (link.getAttribute("href") !== worklogPath) {
    link.setAttribute("href", worklogPath)
  }

  link.classList.toggle("sidebar-row--active", active)
  if (active) {
    link.setAttribute("aria-current", "page")
  } else {
    link.removeAttribute("aria-current")
  }
}

function injectSidebar(worklogPath, active) {
  const sidebar = document.querySelector(SELECTORS.sidebar)
  if (!sidebar) return

  const timesLink = sidebar.querySelector(SELECTORS.sidebarTimesLink)
  if (!timesLink) return

  const timesItem = timesLink.closest("li")
  const list = timesItem?.parentElement
  if (!timesItem || !list) return

  const existing = list.querySelector(SELECTORS.injectedItem)
  if (existing) {
    syncSidebarActiveState(existing, worklogPath, active)
    return
  }

  if (hasPathLink(list, worklogPath)) return

  const li = document.createElement("li")
  li.setAttribute("data-plus-nav-item", ITEM_MARKER)

  const link = document.createElement("a")
  link.setAttribute("href", worklogPath)
  link.className = active ? `${SIDEBAR_ROW_CLASS} sidebar-row--active` : SIDEBAR_ROW_CLASS
  if (active) link.setAttribute("aria-current", "page")

  const icon = document.createElement("i")
  icon.className = "bi bi-calendar3-week sidebar-row__icon shrink-0"
  icon.setAttribute("aria-hidden", "true")

  const text = document.createElement("span")
  text.textContent = LABEL

  link.append(icon, text)
  li.append(link)
  timesItem.insertAdjacentElement("afterend", li)
}

// Known limitation (by design): core's _times_subnav drops TIMES_TABS entries the
// reader's policy refuses, and organisations/shared/_subnav renders no tab strip at
// all when only one tab is left. Readers without TimeSessionGroup#index? therefore
// get no strip on /time-tracking and no Zeiten+ tab there; the sidebar and the
// mobile "More" menu are their entry points. We deliberately do not fabricate a
// strip, because its placement would depend on undocumented core markup.
function injectSubnav(worklogPath) {
  document.querySelectorAll(SELECTORS.subnavList).forEach((list) => {
    const timesLink = list.querySelector('a[href$="/time-tracking"]')
    if (!timesLink) return
    if (list.querySelector(SELECTORS.injectedItem) || hasPathLink(list, worklogPath)) return

    const timesItem = timesLink.closest("li")
    if (!timesItem) return

    const li = document.createElement("li")
    li.setAttribute("data-plus-nav-item", ITEM_MARKER)

    const link = document.createElement("a")
    link.setAttribute("href", worklogPath)
    link.className = SUBNAV_INACTIVE_CLASS
    link.textContent = LABEL

    li.append(link)
    timesItem.insertAdjacentElement("afterend", li)
  })
}

function injectMobileMore(worklogPath) {
  const container = document.querySelector(SELECTORS.mobileMoreContainer)
  if (!container) return

  document.querySelectorAll(SELECTORS.mobileMoreTimesLink).forEach((timesLink) => {
    const timesItem = timesLink.closest("li")
    const list = timesItem?.closest("ul")
    if (!timesItem || !list) return
    if (list.querySelector(SELECTORS.injectedItem) || hasPathLink(list, worklogPath)) return

    const li = document.createElement("li")
    li.setAttribute("data-plus-nav-item", ITEM_MARKER)

    const link = document.createElement("a")
    link.setAttribute("href", worklogPath)

    const icon = document.createElement("i")
    icon.className = "bi bi-calendar3-week"
    icon.setAttribute("aria-hidden", "true")

    const text = document.createElement("span")
    text.textContent = LABEL

    link.append(icon, text)
    li.append(link)
    timesItem.insertAdjacentElement("afterend", li)
  })
}

export function injectNavigation() {
  const orgId = organisationId()
  if (!orgId) return

  const worklogPath = `/org/${encodeURIComponent(orgId)}/zeiten-plus`
  const active = isWorklogPath()

  injectSidebar(worklogPath, active)
  injectSubnav(worklogPath)
  injectMobileMore(worklogPath)
}

let scanQueued = false

function scheduleScan() {
  if (scanQueued) return
  scanQueued = true
  window.setTimeout(() => {
    scanQueued = false
    injectNavigation()
  }, 50)
}

function observe() {
  if (!document.body || document.body.dataset.plusNavigationObserver === "true") return
  document.body.dataset.plusNavigationObserver = "true"

  new MutationObserver(scheduleScan).observe(document.body, { childList: true, subtree: true })
}

function refresh() {
  injectNavigation()
  observe()
}

export default class extends Controller {
  connect() {
    refresh()
  }
}

if (typeof document !== "undefined") {
  document.addEventListener("turbo:load", refresh)
  document.addEventListener("turbo:frame-load", refresh)
  document.addEventListener("turbo:render", refresh)

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", refresh)
  } else {
    refresh()
  }
}
