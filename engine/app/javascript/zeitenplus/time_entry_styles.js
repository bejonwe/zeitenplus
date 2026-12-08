// Self-contained stylesheet for Zeiten+ time-entry forms, dialogs, span badges,
// and active-work timers. Uses upstream theme tokens so Light, Dark, and Pop
// modes render with consistent contrast and borders.

export const STYLE_ID = "zeitenplus-time-entry-styles"

export const TIME_ENTRY_CSS = `
/* ==========================================================================
   Backdrop & Centered Subject Time Dialog
   ========================================================================== */
.zp-te-backdrop {
  position: fixed;
  inset: 0;
  z-index: 65;
  background: rgb(var(--scrim) / 0.45);
  backdrop-filter: blur(2px);
}

.zp-te-backdrop[hidden] {
  display: none;
}

[data-zp-te-card="true"] {
  position: relative;
}

[data-zp-te-dialog="true"]:not(.hidden) {
  position: fixed !important;
  top: 50% !important;
  left: 50% !important;
  right: auto !important;
  bottom: auto !important;
  transform: translate(-50%, -50%) !important;
  margin: 0 !important;
  z-index: 70 !important;
  max-width: calc(100vw - 16px) !important;
  max-height: calc(100dvh - 24px);
  overflow-y: auto;
}

@media (min-width: 640px) {
  [data-zp-te-dialog="true"]:not(.hidden) {
    max-width: calc(100vw - 32px) !important;
    max-height: calc(100vh - 36px);
  }

  turbo-frame[data-zp-te-frame="true"][data-zp-te-has-review="false"] {
    width: min(460px, calc(100vw - 32px)) !important;
  }

  turbo-frame[data-zp-te-frame="true"][data-zp-te-has-review="true"] {
    width: min(840px, calc(100vw - 32px)) !important;
  }
}

@media (max-width: 639px) {
  turbo-frame[data-zp-te-frame="true"] {
    display: block;
    width: calc(100vw - 16px) !important;
  }
}

@media (min-width: 720px) {
  [data-zp-te-card="true"][data-zp-te-has-review="true"] {
    grid-template-columns: minmax(390px, 1.25fr) minmax(290px, 1fr) !important;
  }
}

@media (max-width: 719px) {
  [data-zp-te-card="true"][data-zp-te-has-review="true"] {
    grid-template-columns: minmax(0, 1fr) !important;
    grid-template-areas: "form" "summary" "list" !important;
  }

  [data-zp-te-card="true"][data-zp-te-has-review="true"] [data-zp-te-review-pane="true"] {
    border-left: none !important;
  }

  [data-zp-te-card="true"][data-zp-te-has-review="true"] [data-zp-te-review-pane="true"][class*="[grid-area:summary]"] {
    border-top: 1px solid rgb(var(--cream-200)) !important;
  }
}

[data-zp-te-form-pane="true"] {
  padding: 1.25rem !important;
  min-width: 0;
  position: relative;
}

[data-zp-te-review-pane="true"] {
  padding-left: 1.25rem !important;
  padding-right: 1.25rem !important;
  min-width: 0;
}

[data-zp-te-review-pane="true"][class*="[grid-area:list]"] {
  max-height: 440px;
  overflow-y: auto;
  padding-bottom: 1.25rem !important;
}

[data-zp-te-review-pane="true"][class*="[grid-area:summary]"] {
  padding-top: 1.25rem !important;
  padding-right: 2.75rem !important;
  position: relative;
}

@media (max-width: 639px) {
  [data-zp-te-form-pane="true"] {
    padding: 1rem !important;
  }

  [data-zp-te-review-pane="true"] {
    padding-left: 1rem !important;
    padding-right: 1rem !important;
  }

  [data-zp-te-review-pane="true"][class*="[grid-area:summary]"] {
    padding-top: 1rem !important;
  }

  [data-zp-te-review-pane="true"][class*="[grid-area:list]"] {
    max-height: none;
  }
}

/* ==========================================================================
   Close button & Form Layout
   ========================================================================== */
.zp-te-dialog-head {
  display: flex;
  align-items: baseline;
  gap: 0.5rem;
  padding-right: 2rem;
}

.zp-te-close-btn {
  position: absolute;
  top: 0.75rem;
  right: 0.75rem;
  z-index: 2;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.75rem;
  height: 1.75rem;
  border-radius: 0.45rem;
  border: 1px solid transparent;
  background: transparent;
  color: rgb(var(--cream-500));
  cursor: pointer;
  flex-shrink: 0;
  transition: background-color 0.15s ease, color 0.15s ease;
}

.zp-te-close-btn:hover {
  background: rgb(var(--cream-100));
  color: rgb(var(--cream-900));
}

.zp-te-primary-row {
  display: grid;
  grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
  gap: 0.75rem;
  margin-top: 0.875rem;
  align-items: end;
}

@media (max-width: 399px) {
  .zp-te-primary-row {
    grid-template-columns: minmax(0, 1fr);
  }
}

.zp-te-field {
  display: flex;
  flex-direction: column;
  gap: 0.3rem;
  min-width: 0;
  text-align: left;
}

.zp-te-label-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.35rem;
}

.zp-te-label {
  display: block;
  font-size: 0.75rem;
  font-weight: 600;
  line-height: 1.2;
  color: rgb(var(--cream-700));
  text-align: left;
}

.zp-te-duration-wrap {
  display: flex;
  align-items: center;
  gap: 0.45rem;
  min-width: 0;
}

.zp-te-duration-unit {
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.8125rem;
  font-weight: 500;
  color: rgb(var(--cream-600));
  flex-shrink: 0;
}

.zp-te-input {
  display: block;
  width: 100% !important;
  min-width: 0;
  height: 2.375rem;
  padding: 0.45rem 0.65rem;
  border-radius: 0.5rem;
  border: 1px solid rgb(var(--cream-400) / 0.65);
  background: rgb(var(--white));
  color: rgb(var(--cream-900));
  font-size: 0.875rem;
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  line-height: 1.25;
  transition: border-color 0.15s ease, box-shadow 0.15s ease;
}

.zp-te-input:focus {
  outline: none;
  border-color: rgb(var(--ink));
  box-shadow: 0 0 0 2px rgb(var(--ink) / 0.12);
}

.zp-te-input--text {
  font-family: inherit;
  font-variant-numeric: normal;
  height: auto;
  min-height: 2.375rem;
}

.dark .zp-te-input {
  color-scheme: dark;
  background: rgb(var(--white));
  color: rgb(var(--cream-800));
  border-color: rgb(var(--cream-300));
}

.theme-pop .zp-te-input {
  border-color: rgb(var(--stroke));
}

/* ==========================================================================
   Quick Duration Chips
   ========================================================================== */
.zp-te-quick-chips {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.375rem;
  margin-top: 0.625rem;
}

.zp-te-chip {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0.22rem 0.55rem;
  border-radius: 9999px;
  border: 1px solid rgb(var(--cream-200));
  background: rgb(var(--cream-50));
  color: rgb(var(--cream-700));
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 0.75rem;
  font-weight: 500;
  line-height: 1.2;
  cursor: pointer;
  transition: background-color 0.12s ease, border-color 0.12s ease, color 0.12s ease;
}

.zp-te-chip:hover {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--cream-400));
  color: rgb(var(--cream-900));
}

.zp-te-chip--active {
  background: rgb(var(--btn-primary));
  border-color: rgb(var(--stroke));
  color: #14110c;
  font-weight: 700;
}

.theme-pop .zp-te-chip {
  border-color: rgb(var(--cream-400));
}

.theme-pop .zp-te-chip--active {
  border-color: rgb(var(--stroke));
}

/* ==========================================================================
   Start / End Time Range Well
   ========================================================================== */
.zp-te-span-box {
  margin-top: 0.75rem;
  padding: 0.6875rem 0.75rem;
  border-radius: 0.625rem;
  border: 1px solid rgb(var(--cream-200));
  background: rgb(var(--cream-50));
}

.dark .zp-te-span-box {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--cream-300));
}

.theme-pop .zp-te-span-box {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--cream-400) / 0.6);
}

.zp-te-span-grid {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr);
  gap: 0.5rem;
  align-items: end;
}

@media (max-width: 399px) {
  .zp-te-span-grid {
    grid-template-columns: minmax(0, 1fr);
  }

  .zp-te-span-sep {
    display: none;
  }
}

.zp-te-span-sep {
  display: flex;
  align-items: center;
  justify-content: center;
  height: 2.375rem;
  color: rgb(var(--cream-500));
  font-size: 0.875rem;
  font-weight: 500;
}

.zp-te-end-actions {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
}

.zp-te-now-btn {
  padding: 0.1rem 0.35rem;
  border-radius: 0.3rem;
  border: none;
  background: transparent;
  color: rgb(var(--text-action));
  font-size: 0.6875rem;
  font-weight: 600;
  line-height: 1.2;
  cursor: pointer;
}

.zp-te-now-btn:hover {
  background: rgb(var(--cream-200) / 0.65);
  text-decoration: underline;
}

.zp-te-clear-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.2rem;
  height: 1.2rem;
  border-radius: 9999px;
  border: none;
  background: transparent;
  color: rgb(var(--cream-500));
  font-size: 0.75rem;
  cursor: pointer;
}

.zp-te-clear-btn:hover {
  background: rgb(var(--cream-200));
  color: rgb(var(--cream-900));
}

.zp-te-clear-btn[hidden] {
  display: none;
}

.zp-te-hint {
  margin-top: 0.45rem;
  font-size: 0.75rem;
  line-height: 1.35;
  color: rgb(var(--cream-600));
}

.zp-te-hint--ok {
  color: var(--wash-success-text, #166534);
}

.zp-te-hint--warn {
  color: var(--wash-warning-text, #92400e);
}

.zp-te-hint--error {
  color: var(--wash-danger-text, #b91c1c);
  font-weight: 600;
}

/* ==========================================================================
   Description & Form Action Bar
   ========================================================================== */
.zp-te-desc-wrap {
  margin-top: 0.75rem;
  display: flex;
  flex-direction: column;
  gap: 0.3rem;
}

.zp-te-actions {
  margin-top: 1rem !important;
  padding-top: 0.75rem;
  border-top: 1px solid rgb(var(--cream-200));
  height: auto !important;
  min-height: 2.25rem;
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 0.5rem 0.75rem !important;
}

.zp-te-start-btn {
  display: inline-flex;
  align-items: center;
  gap: 0.35rem;
  padding: 0.42rem 0.72rem;
  border-radius: 0.5rem;
  border: 1px solid rgb(var(--cream-400) / 0.75);
  background: rgb(var(--cream-50));
  color: rgb(var(--cream-800));
  font-size: 0.8125rem;
  font-weight: 600;
  line-height: 1.25;
  cursor: pointer;
  transition: background-color 0.15s ease, border-color 0.15s ease;
}

.zp-te-start-btn:hover {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--ink));
}

.zp-te-start-btn:disabled {
  opacity: 0.55;
  cursor: not-allowed;
}

.theme-pop .zp-te-start-btn {
  border-color: rgb(var(--stroke));
  background: rgb(var(--white));
}

.zp-te-modal-enhanced {
  max-width: min(560px, calc(100vw - 24px)) !important;
}

/* ==========================================================================
   Inline Span Badges (list, review column, timeline)
   ========================================================================== */
.zp-te-span-badge {
  display: inline-flex;
  align-items: center;
  margin-left: 0.3rem;
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-size: 0.6875rem;
  font-weight: 500;
  color: rgb(var(--cream-600));
  white-space: nowrap;
}

.zp-te-span-badge--review {
  margin-left: 0;
}

.zp-te-span-badge--timeline {
  margin-left: 0.4rem;
}

/* ==========================================================================
   Active / Running Work Controls (Header, Banner, Sidebar, Worklog, Finish)
   ========================================================================== */
@keyframes zp-te-pulse {
  0%, 100% {
    opacity: 1;
    transform: scale(1);
  }
  50% {
    opacity: 0.45;
    transform: scale(0.85);
  }
}

.zp-te-pulse-dot {
  display: inline-block;
  width: 0.5rem;
  height: 0.5rem;
  border-radius: 9999px;
  background-color: #16a34a;
  flex-shrink: 0;
  animation: zp-te-pulse 1.8s ease-in-out infinite;
}

.dark .zp-te-pulse-dot {
  background-color: #4ade80;
}

.zp-te-timer-mount {
  display: inline-flex;
  align-items: center;
  margin-left: 0.25rem;
}

.zp-te-timer-trigger {
  display: inline-flex;
  align-items: center;
  gap: 0.25rem;
  padding: 0.12rem 0.45rem;
  border-radius: 0.375rem;
  border: 1px solid rgb(var(--cream-200));
  background: transparent;
  color: rgb(var(--cream-700));
  font-size: 0.75rem;
  font-weight: 500;
  line-height: 1.35;
  cursor: pointer;
  transition: background-color 0.15s ease, color 0.15s ease, border-color 0.15s ease;
}

.zp-te-timer-trigger:hover {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--cream-400));
  color: rgb(var(--cream-900));
}

.zp-te-timer-pill {
  display: inline-flex;
  align-items: center;
  gap: 0.375rem;
  padding: 0.15rem 0.55rem;
  border-radius: 9999px;
  border: 1px solid rgb(var(--cream-200));
  background: var(--wash-success-bg, #dcfce7);
  color: var(--wash-success-text, #166534);
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-size: 0.75rem;
  font-weight: 600;
  line-height: 1.35;
  cursor: pointer;
  transition: filter 0.15s ease;
}

.zp-te-timer-pill:hover {
  filter: brightness(0.96);
}

.zp-te-timer-pill-stop {
  font-family: inherit;
  font-weight: 700;
  text-decoration: underline;
  text-underline-offset: 2px;
}

.zp-te-active-banner {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 0.5rem 0.75rem;
  margin-bottom: 0.75rem;
  padding: 0.6rem 0.75rem;
  border-radius: 0.5rem;
  border: 1px solid rgb(var(--cream-200));
  background: var(--wash-success-bg, #ecfdf5);
  color: var(--wash-success-text, #166534);
}

.zp-te-active-banner-head {
  display: flex;
  align-items: center;
  gap: 0.45rem;
  min-width: 0;
  font-size: 0.8125rem;
  font-weight: 600;
}

.zp-te-active-banner-meta {
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-size: 0.75rem;
}

.zp-te-active-banner-actions {
  display: inline-flex;
  align-items: center;
  gap: 0.4rem;
}

.zp-te-active-btn {
  padding: 0.25rem 0.55rem;
  border-radius: 0.375rem;
  font-size: 0.75rem;
  font-weight: 600;
  line-height: 1.25;
  cursor: pointer;
}

.zp-te-active-btn--primary {
  border: 1px solid rgb(var(--stroke));
  background: rgb(var(--btn-primary));
  color: #14110c;
}

.zp-te-active-btn--ghost {
  border: 1px solid transparent;
  background: transparent;
  color: rgb(var(--cream-700));
}

.zp-te-active-btn--ghost:hover {
  background: rgb(var(--cream-200) / 0.5);
}

.zp-te-worklog-active-slot {
  display: flex;
  flex-direction: column;
  gap: 0.5rem;
}

.zp-te-worklog-active-slot[hidden] {
  display: none;
}

/* Sidebar Active Work Tray */
.zp-te-sidebar-tray {
  padding: 0.5rem 0.75rem;
  border-top: 1px solid rgb(var(--cream-200));
  display: flex;
  flex-direction: column;
  gap: 0.4rem;
}

.zp-te-sidebar-card {
  padding: 0.5rem 0.625rem;
  border-radius: 0.5rem;
  border: 1px solid rgb(var(--cream-200));
  background: rgb(var(--white));
  display: flex;
  flex-direction: column;
  gap: 0.35rem;
}

.dark .zp-te-sidebar-card {
  background: rgb(var(--cream-50));
  border-color: rgb(var(--cream-300));
}

.theme-pop .zp-te-sidebar-card {
  border-color: rgb(var(--stroke));
}

.zp-te-sidebar-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.35rem;
  font-size: 0.75rem;
  color: rgb(var(--cream-700));
}

.zp-te-sidebar-since {
  display: inline-flex;
  align-items: center;
  gap: 0.35rem;
  font-weight: 600;
}

.zp-te-sidebar-elapsed {
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-weight: 700;
  color: rgb(var(--cream-900));
}

.zp-te-sidebar-link {
  display: block;
  font-size: 0.75rem;
  font-weight: 500;
  color: rgb(var(--cream-900));
  text-decoration: none;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.zp-te-sidebar-link:hover {
  text-decoration: underline;
}

.zp-te-sidebar-actions {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 0.35rem;
}

.zp-te-sidebar-btn {
  padding: 0.2rem 0.5rem;
  border-radius: 0.375rem;
  font-size: 0.72rem;
  font-weight: 600;
  line-height: 1.2;
  cursor: pointer;
}

.zp-te-sidebar-btn--stop {
  border: 1px solid rgb(var(--stroke));
  background: rgb(var(--btn-primary));
  color: #14110c;
}

.zp-te-sidebar-btn--discard {
  border: 1px solid transparent;
  background: transparent;
  color: rgb(var(--cream-500));
}

.zp-te-sidebar-btn--discard:hover {
  background: rgb(var(--cream-100));
  color: var(--wash-danger-text, #b91c1c);
}

/* Quick Finish Modal (launched from Sidebar or Worklog) */
.zp-te-finish-backdrop {
  position: fixed;
  inset: 0;
  z-index: 95;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 1rem;
  background: rgb(var(--scrim) / 0.5);
  backdrop-filter: blur(2px);
}

.zp-te-finish-modal {
  position: relative;
  width: min(480px, 100%);
  max-height: calc(100vh - 32px);
  overflow-y: auto;
  border-radius: 0.75rem;
  border: 1px solid rgb(var(--cream-400));
  background: rgb(var(--white));
  color: rgb(var(--cream-900));
  box-shadow: 0 24px 48px -20px rgba(20, 17, 12, 0.55);
  padding: 1.25rem;
}

.dark .zp-te-finish-modal {
  background: rgb(var(--cream-50));
  border-color: rgb(var(--cream-300));
}

.theme-pop .zp-te-finish-modal {
  border: 2px solid rgb(var(--stroke));
  box-shadow: 4px 4px 0 0 rgb(var(--stroke));
}

.zp-te-finish-header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 0.75rem;
  padding-right: 2rem;
}

.zp-te-finish-title {
  font-size: 0.9375rem;
  font-weight: 700;
  color: rgb(var(--cream-900));
  margin: 0;
}

.zp-te-finish-subject {
  margin-top: 0.2rem;
  font-size: 0.75rem;
  color: rgb(var(--cream-600));
}

.zp-te-finish-body {
  margin-top: 0.75rem;
}

.zp-te-finish-error {
  margin-top: 0.65rem;
  padding: 0.5rem 0.65rem;
  border-radius: 0.5rem;
  border: 1px solid var(--wash-danger-text, #fca5a5);
  background: var(--wash-danger-bg, #fef2f2);
  color: var(--wash-danger-text, #b91c1c);
  font-size: 0.75rem;
}

.zp-te-finish-error[hidden] {
  display: none;
}

.zp-te-finish-footer {
  margin-top: 1rem;
  padding-top: 0.75rem;
  border-top: 1px solid rgb(var(--cream-200));
  display: flex;
  align-items: center;
  gap: 0.75rem;
}

.zp-te-finish-submit {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 0.45rem 0.95rem;
  border-radius: 0.5rem;
  border: 1px solid rgb(var(--stroke));
  background: rgb(var(--btn-primary));
  color: #14110c;
  font-size: 0.8125rem;
  font-weight: 700;
  cursor: pointer;
}

.zp-te-finish-submit:disabled {
  opacity: 0.6;
  cursor: not-allowed;
}

.zp-te-finish-cancel {
  border: none;
  background: transparent;
  color: rgb(var(--cream-600));
  font-size: 0.8125rem;
  font-weight: 500;
  cursor: pointer;
}

.zp-te-finish-cancel:hover {
  color: rgb(var(--cream-900));
}

/* Ticket list / board / overview quick Start Working controls */
.zp-te-timer-mount--fallback {
  margin-left: 0;
}

.zp-te-ticket-list-mount {
  display: inline-flex;
  align-items: center;
  flex-shrink: 0;
}

.zp-te-ticket-list-mount--row {
  margin-left: 0.25rem;
}

.zp-te-ticket-list-mount--card {
  margin-left: 0.125rem;
}

.zp-te-ticket-list-mount--mobile {
  margin-left: auto;
  padding-right: 0.5rem;
  align-self: center;
}

.zp-te-overview-ticket-item {
  display: flex;
  align-items: center;
  gap: 0.5rem;
  padding-right: 0.75rem;
}

.zp-te-overview-ticket-item > a {
  flex: 1;
  min-width: 0;
}

.zp-te-ticket-list-mount--overview {
  margin-left: 0.25rem;
}

.zp-te-row-start-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 1.5rem;
  height: 1.5rem;
  padding: 0;
  border-radius: 0.375rem;
  border: 1px solid rgb(var(--cream-300));
  background: rgb(var(--white) / 0.85);
  color: rgb(var(--cream-700));
  font-size: 0.75rem;
  line-height: 1;
  cursor: pointer;
  opacity: 0.78;
  transition: opacity 0.15s ease, background-color 0.15s ease, border-color 0.15s ease, color 0.15s ease;
}

.zp-te-ticket-list-mount--mobile .zp-te-row-start-btn {
  width: 1.875rem;
  height: 1.875rem;
  font-size: 0.875rem;
}

.zp-te-row-start-btn:hover,
.zp-te-row-start-btn:focus-visible {
  opacity: 1;
  outline: none;
  background: rgb(var(--btn-primary));
  border-color: rgb(var(--stroke));
  color: #14110c;
}

.zp-te-row-start-btn:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.dark .zp-te-row-start-btn {
  background: rgb(var(--cream-100));
  border-color: rgb(var(--cream-300));
  color: rgb(var(--cream-700));
}

.dark .zp-te-row-start-btn:hover,
.dark .zp-te-row-start-btn:focus-visible {
  background: rgb(var(--btn-primary));
  border-color: rgb(var(--stroke));
  color: #14110c;
}

.theme-pop .zp-te-row-start-btn {
  border-color: rgb(var(--stroke) / 0.35);
}

.theme-pop .zp-te-row-start-btn:hover,
.theme-pop .zp-te-row-start-btn:focus-visible {
  border-color: rgb(var(--stroke));
}

.zp-te-row-running-pill {
  display: inline-flex;
  align-items: center;
  gap: 0.3rem;
  height: 1.5rem;
  padding: 0 0.45rem;
  border-radius: 9999px;
  border: 1px solid rgb(var(--cream-300));
  background: var(--wash-success-bg, #dcfce7);
  color: var(--wash-success-text, #166534);
  font-family: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, monospace;
  font-variant-numeric: tabular-nums;
  font-size: 0.6875rem;
  font-weight: 700;
  line-height: 1;
  cursor: pointer;
  white-space: nowrap;
  transition: filter 0.15s ease;
}

.zp-te-ticket-list-mount--mobile .zp-te-row-running-pill {
  height: 1.875rem;
  padding: 0 0.55rem;
  font-size: 0.75rem;
}

.zp-te-row-running-pill:hover,
.zp-te-row-running-pill:focus-visible {
  filter: brightness(0.95);
  outline: none;
}
`

export function ensureTimeEntryStyles() {
  if (typeof document === "undefined" || !document.head) return
  if (document.getElementById(STYLE_ID)) return

  const style = document.createElement("style")
  style.id = STYLE_ID
  style.textContent = TIME_ENTRY_CSS
  document.head.appendChild(style)
}
