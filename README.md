# Zeiten+ for Lalabase

**Zeiten+** (`zeitenplus`) is an unofficial extension for [Lalabase](https://github.com/lalabase/lalabase)
(`AGPL-3.0-only`): an additive Rails engine (`zeitenplus`) and Dockerfile that layers cleanly onto
the official Lalabase release image without modifying any upstream files.

For end users and teams, Zeiten+ adds a personal **Zeiten+ worklog** (calendar & sortable list views
with daily/weekly/monthly KPIs), redesigned time-tracking dialogs with optional wall-clock
`Start`/`End` times and quick duration presets, and a live **"Start working"** work timer across
ticket lists, boards, headers, and the sidebar. For integrations and AI assistants, it adds an
extended REST API (`/api/plus/v1`), an extended MCP server (`/api/plus/mcp`, all core tools plus 18
plus tools), token-gated organisation admin APIs, and email/webhook hooks — all reversible at any
time via `ZEITENPLUS=0`.

> Zeiten+ is not affiliated with, endorsed by or supported by the Lalabase project or
> gboyke solutions UG. Lalabase is a registered trademark of gboyke solutions UG; see upstream's
> [TRADEMARKS.md](https://github.com/lalabase/lalabase/blob/main/TRADEMARKS.md).

## Features

_Click any feature below to expand details and screenshots._

<details>
<summary><strong>Personal worklog — Calendar view</strong> — Weekly & daily hour grid with KPI comparisons, overlap packing, and live time indicator</summary>

Zeiten+ adds a dedicated **Zeiten+** workspace at `/org/:organisation_id/zeiten-plus`, integrated
into the left sidebar right below **Times** / **Zeiten**, the Times area sub-navigation bar (when
billings access is available), and the mobile "More" menu.

* **Personal KPI strip:** Compares **Today** vs. Yesterday, **This Week** to date vs. the same
  period last week, and **This Month** to date vs. the same period last month with signed deltas and
  percentage changes.
* **Day, Workweek (5 days), and Week (7 days) views:** Auto-expands hours for early/late bookings
  and renders a live current-time line in your profile time zone.
* **Collision-free overlap packing:** Concurrent entries pack neatly side by side without visual
  overlap, with adaptive card density by duration (`compact`, `medium`, `full`) and an overlap
  indicator.
* **Unscheduled lane & weekend summary:** Duration-only bookings appear in a dedicated
  **Unscheduled** lane at the top of the grid; Workweek mode flags hidden Saturday/Sunday hours
  right on the **Week** toggle.
* **Theme & permission aware:** Respects Light, Dark, and Pop themes, scopes strictly to your own
  permitted time entries (both billed and unbilled), and preserves core billing/subject links.

![Zeiten+ personal worklog calendar view](docs/screenshots/worklog-calendar.png)

</details>

<details>
<summary><strong>Personal worklog — Sortable list view & detail popover</strong> — Grouped daily breakdown with tags, billing status, and quick inspection</summary>

Switch between **Calendar** and **List** views inside the Turbo Frame workspace without losing your
current date or range.

* **Day & Week list views:** Groups bookings by day with per-day entry counts, day totals, and
  period totals.
* **Flexible sorting:** Toggle ascending or descending order within each day (Day view defaults to
  chronological ascending; Week view defaults to newest first).
* **Rich entry rows:** Displays clock spans (`HH:MM–HH:MM`) or `Unscheduled`, duration, color-coded
  project accent, clickable ticket/meeting reference, tags, `Billed` / `Unbilled` status badges, and
  descriptions.
* **Interactive detail popover:** Click any calendar block, unscheduled chip, or list row to inspect
  all tags, full description, span, and subject links without leaving the page.

![Zeiten+ personal worklog list view with detail popover](docs/screenshots/worklog-list.png)

</details>

<details>
<summary><strong>Redesigned time tracking modal & clock spans</strong> — Optional start/end times, live bidirectional calculation, and span badges everywhere</summary>

Zeiten+ enhances Lalabase's existing ticket/meeting time-logging dialogs and the Times overview
modals with optional wall-clock `Start` and `End` times stored in `plus_time_session_spans`.

* **Bidirectional calculation:** Enter `Start` + `End` to calculate `Duration`, or enter `Start` +
  `Duration` (or click a quick chip: `15m`, `30m`, `45m`, `1h`, `1:30`, `2h`) to compute `End` live.
* **One-click controls:** Use **Now** to stamp the current clock time, **Clear time** (`×`) to
  keep only the duration, and inline validation hints for reversed or post-midnight spans.
* **Centered dialog & review pane:** Opens ticket/meeting time entry in a centered modal alongside
  the existing logged entries review pane so you can see total hours and past entries at a glance.
* **Span badges across the app:** Displays `HH:MM–HH:MM` beside durations on the Times list, inside
  the dialog review list, and on ticket timeline cards (fetched in a single batched session request).
* **Consistent across every write:** Editing a duration through core web forms, core API, or core
  MCP keeps the attached clock span consistent automatically, and a dry-runnable Rake task can
  backfill spans from legacy `"HH:MM-HH:MM · "` description prefixes.

![Redesigned time entry modal with clock spans and quick duration chips](docs/screenshots/time-entry-modal.png)

</details>

<details>
<summary><strong>Live work timer ("Start working")</strong> — One-click session tracking from ticket rows, boards, headers, and sidebar</summary>

Start tracking work before you know how long a task will take, backed by persistent
`plus_active_time_sessions` in PostgreSQL so running timers survive page reloads and devices.

* **Start from anywhere:** Click the quick play button (`▶`) directly on ticket table rows, Kanban
  board cards, Overview "My open tickets" rows, or mobile rows (without navigating away from what
  you are reading), click **Start working** in a ticket/meeting header, or start from inside the
  log-time modal with a custom start time and draft description.
* **Always-visible status:** Active timers appear as a live tray card in the left **sidebar**
  (`since HH:MM` + elapsed counter), a pulsing green pill in the ticket header and list row, and a
  **Work in progress** banner at the top of the Zeiten+ worklog.
* **Finish & log work or discard:** Click **Stop & book** on the sidebar card, row pill, or worklog
  banner to open the prefilled **Finish & log work** modal (with `Start`, `End` = now, `Duration`,
  quick duration chips, description, and tags) — or click **Stop & book** in the ticket header to
  review and save inside the ticket dialog. Unwanted timers can be discarded with one click.

![Live active work timer across ticket rows, ticket header, and sidebar](docs/screenshots/active-timer.png)

![Finish and log work modal launched from a running timer](docs/screenshots/quick-finish-modal.png)

</details>

<details>
<summary><strong>Extended REST API (<code>/api/plus/v1</code>)</strong> — Idempotent endpoints for tickets, sub-tasks, time entries, tags, and external refs</summary>

Every endpoint authenticates with Lalabase personal access tokens, respects `current_token.reach`
(organisations and allowed projects) plus Pundit authorization, and supports idempotent writes via
`Idempotency-Key`. See [`engine/API.md`](engine/API.md) for the complete reference.

* **Time entries with spans & tags:** List and filter (`from`, `to`, `project_id`, `ticket_id`,
  `tag`, `creator=me|all`, `billed=true|false|any`) with `meta.total_minutes`; book, update, or
  soft-delete entries with `start_time`/`end_time`, `tags`, and non-blocking `overlaps_existing`
  warnings.
* **One-call ticket creation & sub-tasks:** Create tickets with `parent_id` (sub-tasks),
  `assignee_ids` (UUIDs or `"me"`), initial `status`, `tags`, and `external_refs` in one atomic
  transaction; list direct sub-tasks, progress counts, and ancestor trails via
  `GET /tickets/:id/subtasks`.
* **Ticket tags & cross-project moves:** Add/remove tag names on a ticket
  (`POST /tickets/:id/tags`), preview move impact (`GET /tickets/:id/move_preflight`), and move
  tickets cleanly across projects (`POST /tickets/:id/move`).
* **Organisation tag directory & token identity:** Inspect every tag's usage counts across tickets,
  time entries, notes, and documents (`GET /organisations/:organisation_id/tags`), and check
  `plus_version` + `admin_writes` via `GET /api/plus/v1/me`.

</details>

<details>
<summary><strong>Extended MCP server for AI assistants (<code>/api/plus/mcp</code>)</strong> — Full core toolset plus 18 Zeiten+ tools over one endpoint</summary>

Point MCP-capable clients (Claude, Cursor, custom agents, n8n workflows) at `POST /api/plus/mcp`
using the same Lalabase personal access token:

* **Drop-in superset:** Exposes every core Lalabase MCP tool in its pinned order, followed by 18
  Zeiten+ tools (see [`engine/API.md`](engine/API.md)):
  * **Tickets & sub-tasks:** `create_ticket_plus`, `list_subtasks`, `set_ticket_tags`, `move_ticket`
    (with `dry_run` preflight)
  * **Time tracking:** `list_time_sessions`, `create_time_session_plus`, `update_time_session`,
    `delete_time_session`, `bill_time_sessions` (admin; with `dry_run`)
  * **Tags & projects (read + admin):** `list_tags`, `create_project`, `update_project`,
    `upsert_status_option` (with `apply_to_all_projects`), `merge_status_option`, `rename_tag`,
    `merge_tags`, `delete_tag`
  * **Email:** `reply_by_email`
* **Least-privilege tool visibility:** Read-only tokens automatically hide all mutating tools; tokens
  without the `admin_writes` grant never see admin configuration tools. Destructive actions
  (`delete_time_session`, `delete_tag`) require `confirm: true`, and all writes share idempotency
  and coded refusals with REST.

</details>

<details>
<summary><strong>Token-gated organisation admin APIs</strong> — Opt-in automation for projects, status options, and tags</summary>

Organisation-wide configuration writes are gated by **both** the user's Pundit permissions and an
explicit per-token `admin_writes` grant stored in `plus_token_permissions` (managed via Rake tasks).

* **Projects:** Create projects with full Lalabase web defaults (`Projects::DefaultAttributeService`
  and `Projects::DefaultSmartFolderService`) and rename or update project descriptions via REST or
  MCP+.
* **Status & select options:** Upsert individual select/multiselect options (value, `de`/`en`
  labels, hex color, system functions, position — optionally across all projects in one MCP+ call)
  and merge options into another option cleanly.
* **Tag governance:** Rename tags, merge duplicate tags into a canonical tag, and delete unused or
  unwanted tags with audited activity log entries (`Zeitenplus::Actors::DestroyTag`).

</details>

<details>
<summary><strong>Email & webhook integration hooks</strong> — External ID deduplication, routing rules, attachments, and signed outbound replies</summary>

Built-in primitives for connecting external email automation pipelines (such as n8n or Postmark/IMAP
workers) directly to Lalabase tickets and comments:

* **External ID registry (`plus_external_refs`):** Map external identifiers (such as
  `email_message_id`) onto tickets or comments for deduplicated ticket/comment creation and fast
  lookups via `GET /api/plus/v1/external_refs`.
* **Comments & file attachments:** Post comments with external refs (`POST /tickets/:ticket_id/posts`)
  and upload attachments (`POST /posts/:post_id/attachments`) enforcing Lalabase's native file size
  and content-type checks.
* **Signed outbound email replies:** Create a comment marked "Sent by email" and enqueue an
  HMAC-SHA256-signed webhook (`X-Plus-Signature`) to `PLUS_N8N_EMAIL_WEBHOOK_URL` using
  `POST /api/plus/v1/tickets/:ticket_id/email_replies` or MCP+ `reply_by_email`.
* **Email routing rules:** Manage ordered regex-based sender/subject → project routing rules per
  organisation via `/api/plus/v1/organisations/:organisation_id/email_routing_rules`.

</details>

## How it is built

`Dockerfile` layers the engine and two thin overlay files directly onto the published upstream
release image (`FROM ghcr.io/lalabase/lalabase:<tag>`; the default `ARG UPSTREAM_TAG` always equals
[`UPSTREAM_VERSION`](UPSTREAM_VERSION)):

* [`engine/`](engine/) — the `zeitenplus` Rails engine (controllers, services, models,
  migrations, Stimulus controllers, locales, specs; see [`engine/API.md`](engine/API.md))
* [`overlay/`](overlay/) — `config/initializers/zeitenplus.rb` (boots the engine unless
  `ZEITENPLUS=0`) and `lib/tasks/zeitenplus.rake` (exposes `plus:*` and
  `zeitenplus:db:migrate` tasks)
* [`Dockerfile`](Dockerfile) — copies `engine/` and `overlay/` onto the upstream image and runs
  `assets:precompile` so the engine's Stimulus controllers and stylesheets are included in the asset
  manifest and importmap

## Deploying with Docker Compose

There is no public Zeiten+ image. You build it yourself from this repository; the build pulls the
official upstream image and adds the engine on top. (CI pushes a private image to GHCR for the
maintainer's own deployments; it is not available to others.)

1. Get upstream's `compose.yml` and `.env.docker.example` from the Lalabase release tag listed in
   [`UPSTREAM_VERSION`](UPSTREAM_VERSION), and configure `.env` per upstream's instructions.
2. Clone this repository at the latest release tag (see [Releases](https://github.com/bejonwe/zeitenplus/releases)) next to `compose.yml` and copy the override:
   ```sh
   git clone --branch v0.17.0 https://github.com/bejonwe/zeitenplus.git
   cp zeitenplus/compose.override.example.yml compose.override.yml
   ```
3. Optionally add to `.env`:
   * `ZEITENPLUS_SRC` — path or git URL of this repository (default `./zeitenplus`)
   * `PLUS_N8N_EMAIL_WEBHOOK_URL` and `PLUS_WEBHOOK_SECRET` (only for outbound signed email webhooks)
4. Build and start:
   ```sh
   docker compose -f compose.yml -f compose.override.yml build --pull
   docker compose -f compose.yml -f compose.override.yml up -d
   ```
   The entrypoint runs `db:prepare`, which invokes `zeitenplus:db:migrate` automatically. You can
   also run `docker compose exec web ./bin/rails zeitenplus:db:migrate` explicitly at any time.

To update, check out the new release tag:
```sh
git -C zeitenplus fetch --tags
git -C zeitenplus checkout v<new-version>
```
Switch upstream's `compose.yml` to the new `UPSTREAM_VERSION` tag, read upstream's upgrade notes and
[`CHANGELOG.md`](CHANGELOG.md), then repeat step 4.

Without Compose: `docker build -t zeitenplus:local .` builds the same image.

To bisect an issue against untouched upstream behaviour without rebuilding, set
`ZEITENPLUS=0` in `.env` and restart.

## Versioning

Zeiten+ follows two-axis versioning: SemVer (`vX.Y.Z` in
[`engine/lib/zeitenplus/version.rb`](engine/lib/zeitenplus/version.rb)) for Zeiten+ itself, paired
with the pinned upstream Lalabase CalVer release in [`UPSTREAM_VERSION`](UPSTREAM_VERSION). See
[`CHANGELOG.md`](CHANGELOG.md) for release notes and [`docs/VERSIONING.md`](docs/VERSIONING.md) for
bump and release rules.

## Rake tasks

```sh
# Grant/revoke organisation admin writes for a personal access token
bin/rails 'plus:tokens:grant_admin[<token_uuid>]'
bin/rails 'plus:tokens:revoke_admin[<token_uuid>]'
bin/rails 'plus:tokens:list'

# Backfill start/end spans from leading "HH:MM-HH:MM · " prefixes in descriptions
bin/rails 'plus:time_sessions:backfill_spans'                  # dry run
bin/rails 'plus:time_sessions:backfill_spans[<organisation_uuid>,1]'     # apply

# Run pending engine migrations (also invoked automatically by db:prepare)
bin/rails zeitenplus:db:migrate
```

## Development & testing

See [`engine/CONVENTIONS.md`](engine/CONVENTIONS.md) and [`docs/UPGRADING.md`](docs/UPGRADING.md):

```sh
./script/test                                  # prepare isolated DB/assets if needed + run engine specs
./script/test plus/engine/spec/boot_spec.rb    # run a single spec file quickly
./script/gate                                  # full local gate (engine + seam guards + RuboCop + docker_check)
```

## License

Copyright (C) 2026 Jonathan Weber.

Zeiten+ is free software, licensed under the GNU Affero General Public License, version 3 only
(`AGPL-3.0-only`) — see [`LICENSE`](LICENSE). It is a work based on Lalabase, which is licensed
under the same terms. If you run a modified version as a network service, the AGPL requires you to
offer its source code to its users.
