// Shared time/duration math utilities for Zeiten+ time entry forms and active timers.

export const MAX_DURATION_MINUTES = 24 * 60

// "HH:MM" or "H:MM" -> minutes since midnight (0..1439), or null.
export function clockMinutes(value) {
  const match = /^([01]?\d|2[0-3]):([0-5]\d)$/.exec(String(value || "").trim())
  return match ? Number(match[1]) * 60 + Number(match[2]) : null
}

// Minutes since midnight (0..1439) -> "HH:MM", or null if out of bounds.
export function formatClock(minutes) {
  if (!Number.isInteger(minutes) || minutes < 0 || minutes >= MAX_DURATION_MINUTES) return null
  const hours = Math.floor(minutes / 60)
  const mins = minutes % 60
  return `${String(hours).padStart(2, "0")}:${String(mins).padStart(2, "0")}`
}

// Parses "HH:MM", decimal hours ("1.5", "1,5"), or integer minutes ("90") -> 1..1440, or null.
export function parseDurationMinutes(value) {
  const cleaned = String(value || "").trim().replace(",", ".")
  if (!cleaned) return null

  let total = null
  if (cleaned.includes(":")) {
    const parts = cleaned.split(":")
    if (parts.length !== 2) return null
    if (!/^\d+$/.test(parts[0]) || !/^\d{1,2}$/.test(parts[1])) return null
    const hours = Number(parts[0])
    const mins = Number(parts[1])
    if (mins >= 60) return null
    total = hours * 60 + mins
  } else if (cleaned.includes(".")) {
    if (!/^\d+(\.\d+)?$/.test(cleaned)) return null
    total = Math.floor(Number(cleaned) * 60 + 1e-9)
  } else if (/^\d+$/.test(cleaned)) {
    total = Number(cleaned)
  } else {
    return null
  }

  if (!Number.isFinite(total) || total <= 0 || total > MAX_DURATION_MINUTES) return null
  return total
}

// Minutes -> zero-padded "HH:MM" (suitable for core durationInput).
export function formatDuration(minutes) {
  if (!Number.isFinite(minutes) || minutes <= 0) return ""
  const whole = Math.round(minutes)
  const hours = Math.floor(whole / 60)
  const mins = whole % 60
  return `${String(hours).padStart(2, "0")}:${String(mins).padStart(2, "0")}`
}

// Minutes -> compact "H:MM" without leading hour zero (for live badges).
export function formatCompactDuration(minutes) {
  const whole = Math.max(0, Math.round(Number(minutes) || 0))
  const hours = Math.floor(whole / 60)
  const mins = whole % 60
  return `${hours}:${String(mins).padStart(2, "0")}`
}

// Difference between two wall-clock strings as "HH:MM", or null if invalid/non-positive.
export function spanDuration(start, end) {
  const startMinutes = clockMinutes(start)
  const endMinutes = clockMinutes(end)
  if (startMinutes === null || endMinutes === null || endMinutes <= startMinutes) return null

  return formatDuration(endMinutes - startMinutes)
}

// Current date & clock in the given IANA time zone (falling back to browser local).
export function zonedNow(timeZone) {
  const now = new Date()
  try {
    const parts = Object.fromEntries(
      new Intl.DateTimeFormat("en-CA", {
        timeZone: timeZone || undefined,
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
    const hour = parts.hour === "24" ? "00" : parts.hour
    const clock = `${hour}:${parts.minute}`
    return {
      isoDate: `${parts.year}-${parts.month}-${parts.day}`,
      clock,
      minutes: Number(hour) * 60 + Number(parts.minute)
    }
  } catch {
    const pad = (n) => String(n).padStart(2, "0")
    const hours = now.getHours()
    const mins = now.getMinutes()
    return {
      isoDate: `${now.getFullYear()}-${pad(now.getMonth() + 1)}-${pad(now.getDate())}`,
      clock: `${pad(hours)}:${pad(mins)}`,
      minutes: hours * 60 + mins
    }
  }
}

// Whole elapsed minutes from (occurredOnIso, startClock) until now in timeZone.
export function elapsedMinutesSince(occurredOnIso, startClock, timeZone) {
  const startMin = clockMinutes(startClock)
  if (startMin === null) return 0

  const now = zonedNow(timeZone)
  if (!occurredOnIso || occurredOnIso === now.isoDate) {
    return Math.max(0, now.minutes - startMin)
  }

  const startDay = Date.parse(`${occurredOnIso}T00:00:00Z`)
  const nowDay = Date.parse(`${now.isoDate}T00:00:00Z`)
  if (Number.isNaN(startDay) || Number.isNaN(nowDay)) {
    return Math.max(0, now.minutes - startMin)
  }

  const dayDiff = Math.round((nowDay - startDay) / 86400000)
  return Math.max(0, dayDiff * MAX_DURATION_MINUTES + now.minutes - startMin)
}

function computeStatus(startMin, endMin, durMin) {
  if (startMin === null && endMin === null) return "empty"
  if (startMin !== null && endMin !== null) {
    return endMin > startMin ? "valid" : "end_before_start"
  }
  if (startMin !== null && durMin !== null) {
    return startMin + durMin < MAX_DURATION_MINUTES ? "valid" : "past_midnight"
  }
  if (endMin !== null && durMin !== null) {
    return endMin - durMin >= 0 ? "valid" : "before_midnight"
  }
  return "start_only"
}

// Bidirectional reconciliation across Start, End, and Duration.
// Returns { start, end, duration, lastDriver, status } without touching the DOM.
export function reconcileTimeFields({ changed, start, end, duration, lastDriver = null }) {
  let nextStart = String(start ?? "")
  let nextEnd = String(end ?? "")
  let nextDuration = String(duration ?? "")
  let nextDriver = lastDriver
  let status = "empty"

  const startMin = clockMinutes(nextStart)
  const endMin = clockMinutes(nextEnd)
  const durMin = parseDurationMinutes(nextDuration)

  if (changed === "duration") {
    nextDriver = "duration"
    if (startMin !== null && durMin !== null) {
      const target = startMin + durMin
      if (target < MAX_DURATION_MINUTES) {
        nextEnd = formatClock(target)
        status = "valid"
      } else {
        nextEnd = ""
        status = "past_midnight"
      }
    } else if (startMin === null && endMin !== null && durMin !== null) {
      const target = endMin - durMin
      if (target >= 0) {
        nextStart = formatClock(target)
        status = "valid"
      } else {
        status = "before_midnight"
      }
    } else {
      status = computeStatus(startMin, endMin, durMin)
    }
  } else if (changed === "end") {
    nextDriver = "end"
    if (startMin !== null && endMin !== null) {
      if (endMin > startMin) {
        nextDuration = formatDuration(endMin - startMin)
        status = "valid"
      } else {
        status = "end_before_start"
      }
    } else if (startMin === null && endMin !== null && durMin !== null) {
      const target = endMin - durMin
      if (target >= 0) {
        nextStart = formatClock(target)
        status = "valid"
      } else {
        status = "before_midnight"
      }
    } else {
      status = computeStatus(startMin, endMin, durMin)
    }
  } else if (changed === "start") {
    if (startMin !== null) {
      if (lastDriver === "duration" && durMin !== null) {
        const target = startMin + durMin
        if (target < MAX_DURATION_MINUTES) {
          nextEnd = formatClock(target)
          status = "valid"
        } else {
          nextEnd = ""
          status = "past_midnight"
        }
      } else if (endMin !== null) {
        if (endMin > startMin) {
          nextDuration = formatDuration(endMin - startMin)
          status = "valid"
        } else {
          status = "end_before_start"
        }
      } else if (durMin !== null) {
        nextDriver = "duration"
        const target = startMin + durMin
        if (target < MAX_DURATION_MINUTES) {
          nextEnd = formatClock(target)
          status = "valid"
        } else {
          nextEnd = ""
          status = "past_midnight"
        }
      } else {
        status = "start_only"
      }
    } else {
      status = computeStatus(startMin, endMin, durMin)
    }
  } else {
    if (startMin !== null && endMin !== null && endMin > startMin && durMin === null) {
      nextDuration = formatDuration(endMin - startMin)
      nextDriver = "end"
    }
    status = computeStatus(startMin, endMin, parseDurationMinutes(nextDuration))
  }

  return {
    start: nextStart,
    end: nextEnd,
    duration: nextDuration,
    lastDriver: nextDriver,
    status
  }
}
