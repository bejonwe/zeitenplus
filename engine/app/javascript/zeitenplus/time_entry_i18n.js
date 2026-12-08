// Localized strings for Zeiten+ time-entry enhancements and active work timers.

const STRINGS = {
  de: {
    start: "Start",
    end: "Ende",
    date: "Datum",
    duration: "Dauer",
    description: "Beschreibung",
    descriptionPlaceholder: "Woran hast du gearbeitet?",
    tags: "Tags",
    tagsPlaceholder: "Komma getrennt",
    now: "Jetzt",
    clearTime: "Uhrzeit löschen",
    close: "Schließen",
    hintDefault: "Optional · berechnet Endzeit oder Dauer",
    hintValidSpan: "Zeitraum %{start}–%{end} (%{duration} h)",
    hintEndBeforeStart: "Die Endzeit muss nach der Startzeit liegen.",
    hintPastMidnight: "Endzeit überschreitet 24:00 — wird ohne Uhrzeit gespeichert.",
    hintBeforeMidnight: "Startzeit würde vor 00:00 liegen.",
    hintStartOnly: "Ohne Endzeit oder Dauer wird keine Uhrzeit gespeichert.",
    startLabel: "Starten",
    startWork: "Arbeit starten",
    starting: "Startet…",
    runningSince: "Läuft seit %{time}",
    sinceShort: "seit %{time}",
    stopLabel: "Beenden",
    stopAndBook: "Beenden & buchen",
    applyToForm: "Übernehmen",
    discardLabel: "Verwerfen",
    activeBannerTitle: "Laufende Arbeit",
    finishTitle: "Arbeit beenden & buchen",
    saveLabel: "Speichern",
    savingLabel: "Speichert…",
    cancelLabel: "Abbrechen",
    selectProjectFirst: "Bitte zuerst ein Projekt wählen.",
    durationRequired: "Bitte Dauer oder Start- und Endzeit angeben.",
    genericError: "Aktion fehlgeschlagen. Bitte erneut versuchen."
  },
  en: {
    start: "Start",
    end: "End",
    date: "Date",
    duration: "Duration",
    description: "Description",
    descriptionPlaceholder: "What did you work on?",
    tags: "Tags",
    tagsPlaceholder: "comma separated",
    now: "Now",
    clearTime: "Clear time",
    close: "Close",
    hintDefault: "Optional · calculates end time or duration",
    hintValidSpan: "Time span %{start}–%{end} (%{duration} h)",
    hintEndBeforeStart: "The end time must be after the start time.",
    hintPastMidnight: "End time passes midnight — saved without clock span.",
    hintBeforeMidnight: "Start time would fall before 00:00.",
    hintStartOnly: "Without an end time or duration, no clock span is saved.",
    startLabel: "Start",
    startWork: "Start working",
    starting: "Starting…",
    runningSince: "Running since %{time}",
    sinceShort: "since %{time}",
    stopLabel: "Stop & book",
    stopAndBook: "Finish & book",
    applyToForm: "Apply",
    discardLabel: "Discard",
    activeBannerTitle: "Work in progress",
    finishTitle: "Finish & log work",
    saveLabel: "Save",
    savingLabel: "Saving…",
    cancelLabel: "Cancel",
    selectProjectFirst: "Please select a project first.",
    durationRequired: "Please enter a duration or start and end times.",
    genericError: "Action failed. Please try again."
  }
}

export function currentLang() {
  if (typeof document === "undefined") return "en"
  const lang = (document.documentElement.lang || "en").slice(0, 2).toLowerCase()
  return STRINGS[lang] ? lang : "en"
}

export function t(key, vars = {}) {
  const dict = STRINGS[currentLang()] || STRINGS.en
  let text = dict[key] ?? STRINGS.en[key] ?? key
  Object.entries(vars).forEach(([varKey, value]) => {
    text = text.replaceAll(`%{${varKey}}`, String(value ?? ""))
  })
  return text
}
