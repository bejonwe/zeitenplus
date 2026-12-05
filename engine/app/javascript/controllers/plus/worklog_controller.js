import { Controller } from "@hotwired/stimulus"

const POPOVER_MARGIN_PX = 12
const POPOVER_GAP_PX = 8
const NOW_LINE_INTERVAL_MS = 60000

// Interactive worklog controller: manages detail popovers for calendar blocks,
// unscheduled chips, and list rows, plus the live current-time line.
export default class extends Controller {
  static targets = ["popover", "popoverBody", "nowLine", "grid"]
  static values = {
    startHour: Number,
    endHour: Number,
    pxPerHour: Number,
    todayIso: String,
    timeZone: String
  }

  connect() {
    this.activeTrigger = null
    this.leavingPage = false
    if (this.popoverOpen) this.closePopover({ restoreFocus: false })

    this.handleKeydown = this.handleKeydown.bind(this)
    this.handleOutsideClick = this.handleOutsideClick.bind(this)
    this.handleResize = this.handleResize.bind(this)
    this.handleScroll = this.handleScroll.bind(this)
    this.handleBeforeVisit = this.handleBeforeVisit.bind(this)
    this.handleBeforeCache = this.handleBeforeCache.bind(this)

    document.addEventListener("keydown", this.handleKeydown)
    document.addEventListener("click", this.handleOutsideClick)
    document.addEventListener("turbo:before-visit", this.handleBeforeVisit)
    document.addEventListener("turbo:before-cache", this.handleBeforeCache)
    window.addEventListener("resize", this.handleResize)
    // Capture phase so scrolling of any ancestor (window, .zp-wl-calendar-scroll) is seen.
    document.addEventListener("scroll", this.handleScroll, { capture: true, passive: true })

    this.updateNowLine()
    this.nowLineInterval = window.setInterval(() => this.updateNowLine(), NOW_LINE_INTERVAL_MS)
  }

  disconnect() {
    document.removeEventListener("keydown", this.handleKeydown)
    document.removeEventListener("click", this.handleOutsideClick)
    document.removeEventListener("turbo:before-visit", this.handleBeforeVisit)
    document.removeEventListener("turbo:before-cache", this.handleBeforeCache)
    window.removeEventListener("resize", this.handleResize)
    document.removeEventListener("scroll", this.handleScroll, { capture: true })

    if (this.scrollFrame) {
      window.cancelAnimationFrame(this.scrollFrame)
      this.scrollFrame = null
    }

    if (this.nowLineInterval) {
      window.clearInterval(this.nowLineInterval)
      this.nowLineInterval = null
    }
  }

  get popoverOpen() {
    return Boolean(this.hasPopoverTarget && !this.popoverTarget.hidden)
  }

  ownsEscape() {
    return this.popoverOpen
  }

  openPopover(event) {
    const targetEl = event.target instanceof Element ? event.target : event.target?.parentElement
    if (targetEl?.closest("a[href]")) return

    if (event.type === "keydown") {
      if (event.key !== "Enter" && event.key !== " ") return
      event.preventDefault()
    }

    if (!this.hasPopoverTarget || !this.hasPopoverBodyTarget) return

    const trigger = event.currentTarget.closest("[data-zp-block]") || event.currentTarget
    const template = trigger?.querySelector("template[data-zp-popover-template]")
    if (!template) return

    if (this.popoverOpen && this.activeTrigger === trigger) {
      this.closePopover()
      return
    }

    event.stopPropagation()
    this.leavingPage = false

    this.clearSelectedTrigger()

    this.popoverBodyTarget.innerHTML = ""
    this.popoverBodyTarget.appendChild(template.content.cloneNode(true))
    this.popoverTarget.hidden = false

    this.activeTrigger = trigger
    trigger.classList.add("zp-wl-block--selected")
    trigger.setAttribute("aria-expanded", "true")

    this.positionPopover(trigger)

    const closeBtn = this.popoverTarget.querySelector("[data-zp-popover-close]")
    if (closeBtn) closeBtn.focus({ preventScroll: true })
  }

  closePopover(eventOrOptions = {}) {
    if (!this.hasPopoverTarget) return

    const isEvent = typeof Event !== "undefined" && eventOrOptions instanceof Event
    const restoreFocus = isEvent ? true : Boolean(eventOrOptions?.restoreFocus)
    const trigger = this.activeTrigger
    const focusInsidePopover = Boolean(
      document.activeElement && this.popoverTarget.contains(document.activeElement)
    )

    this.popoverTarget.hidden = true
    if (this.hasPopoverBodyTarget) this.popoverBodyTarget.innerHTML = ""

    this.clearSelectedTrigger()
    this.activeTrigger = null

    if ((restoreFocus || focusInsidePopover) && trigger?.isConnected) {
      trigger.focus({ preventScroll: true })
    }
  }

  handleKeydown(event) {
    if (event.key === "Escape" && this.ownsEscape()) {
      event.preventDefault()
      this.closePopover({ restoreFocus: true })
    }
  }

  handleOutsideClick(event) {
    if (!this.popoverOpen) return

    const target = event.target instanceof Node ? event.target : null
    const targetEl = target instanceof Element ? target : target?.parentElement
    if (targetEl?.closest("[data-zp-popover-close]") && this.popoverTarget.contains(targetEl)) {
      this.closePopover({ restoreFocus: true })
      return
    }

    if (target && (this.popoverTarget.contains(target) || this.activeTrigger?.contains(target))) {
      return
    }

    this.closePopover({ restoreFocus: false })
  }

  handleResize() {
    if (!this.popoverOpen || !this.activeTrigger) return

    if (!this.activeTrigger.isConnected) {
      this.closePopover({ restoreFocus: false })
      return
    }

    this.positionPopover(this.activeTrigger)
  }

  handleScroll(event) {
    if (!this.popoverOpen || !this.activeTrigger) return
    // Scrolling inside the popover itself must not move it.
    if (event.target instanceof Node && this.popoverTarget.contains(event.target)) return
    if (this.scrollFrame) return

    this.scrollFrame = window.requestAnimationFrame(() => {
      this.scrollFrame = null
      if (!this.popoverOpen || !this.activeTrigger) return

      // A block scrolled fully out of view has nothing left to point at.
      const rect = this.activeTrigger.isConnected ? this.activeTrigger.getBoundingClientRect() : null
      if (!rect || rect.bottom < 0 || rect.top > window.innerHeight ||
          rect.right < 0 || rect.left > window.innerWidth) {
        this.closePopover({ restoreFocus: false })
        return
      }

      this.positionPopover(this.activeTrigger)
    })
  }

  handleBeforeVisit(event) {
    // Promoted `data-turbo-action="advance"` frame visits fire after history.pushState
    // with event.detail.url === window.location.href and willRender: false; do not mark
    // those as leaving the page or their delayed cacheSnapshot() closes newly opened popovers.
    const nextUrl = event.detail?.url
    this.leavingPage = Boolean(nextUrl && nextUrl !== window.location.href)
  }

  handleBeforeCache() {
    const shouldClose = this.leavingPage
    this.leavingPage = false
    if (shouldClose && this.popoverOpen) this.closePopover({ restoreFocus: false })
  }

  updateNowLine() {
    if (!this.hasNowLineTarget) return

    const { isoDate, minutes } = this.zonedNow()

    // The today column is chosen on the server in the user's time zone. Once that
    // date has passed (page left open over midnight) the line no longer belongs there.
    if (this.hasTodayIsoValue && this.todayIsoValue && isoDate !== this.todayIsoValue) {
      this.nowLineTargets.forEach((line) => {
        line.hidden = true
      })
      return
    }

    const startHour = this.hasStartHourValue ? this.startHourValue : 0
    const endHour = this.hasEndHourValue ? this.endHourValue : 24
    const pxPerHour = this.hasPxPerHourValue && this.pxPerHourValue > 0 ? this.pxPerHourValue : 60

    const startMin = startHour * 60
    const endMin = endHour * 60

    if (minutes < startMin || minutes > endMin) {
      this.nowLineTargets.forEach((line) => {
        line.hidden = true
      })
      return
    }

    const topPx = `${((minutes - startMin) * pxPerHour) / 60}px`
    this.nowLineTargets.forEach((line) => {
      line.hidden = false
      line.style.top = topPx
    })
  }

  // Current date and minutes since midnight in the user's profile time zone (the zone
  // the server used to pick the today column), not the browser's local zone.
  zonedNow() {
    const now = new Date()
    const timeZone = this.hasTimeZoneValue && this.timeZoneValue ? this.timeZoneValue : undefined

    try {
      const parts = Object.fromEntries(
        new Intl.DateTimeFormat("en-CA", {
          timeZone,
          year: "numeric",
          month: "2-digit",
          day: "2-digit",
          hour: "2-digit",
          minute: "2-digit",
          hourCycle: "h23"
        })
          .formatToParts(now)
          .map(({ type, value }) => [type, value])
      )

      return {
        isoDate: `${parts.year}-${parts.month}-${parts.day}`,
        minutes: Number(parts.hour) * 60 + Number(parts.minute)
      }
    } catch (_error) {
      const pad = (n) => String(n).padStart(2, "0")
      return {
        isoDate: `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`,
        minutes: now.getHours() * 60 + now.getMinutes()
      }
    }
  }

  clearSelectedTrigger() {
    this.element.querySelectorAll(".zp-wl-block--selected").forEach((el) => {
      el.classList.remove("zp-wl-block--selected")
    })

    if (this.activeTrigger) {
      this.activeTrigger.classList.remove("zp-wl-block--selected")
      this.activeTrigger.setAttribute("aria-expanded", "false")
    }
  }

  positionPopover(trigger) {
    if (!this.hasPopoverTarget || !trigger) return

    const vw = window.innerWidth
    const vh = window.innerHeight
    const trigRect = trigger.getBoundingClientRect()
    const popRect = this.popoverTarget.getBoundingClientRect()
    const popWidth = popRect.width || Math.min(360, vw - POPOVER_MARGIN_PX * 2)
    const popHeight = popRect.height || 240

    let left = trigRect.right + POPOVER_GAP_PX
    let placedHorizontally = true

    if (left + popWidth > vw - POPOVER_MARGIN_PX) {
      const leftCandidate = trigRect.left - POPOVER_GAP_PX - popWidth
      if (leftCandidate >= POPOVER_MARGIN_PX) {
        left = leftCandidate
      } else {
        placedHorizontally = false
        left = Math.max(POPOVER_MARGIN_PX, Math.min(trigRect.left, vw - POPOVER_MARGIN_PX - popWidth))
      }
    }

    left = Math.max(POPOVER_MARGIN_PX, Math.min(left, vw - POPOVER_MARGIN_PX - popWidth))

    let top = placedHorizontally ? trigRect.top : trigRect.bottom + POPOVER_GAP_PX
    if (!placedHorizontally && top + popHeight > vh - POPOVER_MARGIN_PX) {
      const aboveCandidate = trigRect.top - POPOVER_GAP_PX - popHeight
      if (aboveCandidate >= POPOVER_MARGIN_PX) {
        top = aboveCandidate
      }
    }

    if (top + popHeight > vh - POPOVER_MARGIN_PX) {
      top = vh - POPOVER_MARGIN_PX - popHeight
    }
    top = Math.max(POPOVER_MARGIN_PX, top)

    this.popoverTarget.style.left = `${Math.round(left)}px`
    this.popoverTarget.style.top = `${Math.round(top)}px`
  }
}
