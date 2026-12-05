# Changelog — zeitenplus engine

Newest first. One entry per release.

## 0.16.0 — Zeiten+ personal hours dashboard, calendar & sortable list

- Added `GET /org/:organisation_id/zeiten-plus` (`Zeitenplus::WorklogController#index`),
  inheriting `::Organisations::BaseController`, gated by
  `TimeSessionNavigationService#can_show_all_time_sessions_menu?`, and scoped to
  `current_user`'s own non-deleted entries through `policy_scope(::TimeSession)`
  across both billed and unbilled bookings.
- Added Tier B navigation injection (`controllers/plus/navigation_controller.js`)
  for **Zeiten+** right below **Zeiten** in `#sidebar`, in core's Times subnav
  tab strip, and in `mobile/more`, plus core's `organisations/shared/subnav` on
  the Zeiten+ page itself. Readers without billings access (`TimeSessionGroup#index?`)
  see no Times tab strip in core, so for them the sidebar and `mobile/more` are
  the only entry points.
- Added `Zeitenplus::Worklog::Summary`: computes Today vs. Yesterday, This Week
  to date vs. the same span of the previous week (ISO Monday), and This Month to
  date vs. the same span of the previous month (`Date#prev_month` clamping), with
  signed deltas, safe `%`, and directions in a single PostgreSQL `FILTER` query.
- Added `Zeitenplus::Worklog::CalendarLayout` and `Zeitenplus::Worklog::Query`:
  pure interval-graph column packing for overlapping bookings (`a.start < b.end && b.start < a.end`,
  rightward `col_span` expansion), adaptive block density (`compact`/`medium`/`full`),
  auto-expanded hour grid, unscheduled all-day lane, weekend hidden-hours badge,
  deterministic first-tag ordering, permission-gated ticket/meeting links, and
  daily (`asc` default) / weekly (`desc` default) list views inside a Turbo Frame.
- Added theme-aware `zeitenplus/worklog.css` supporting Light, Dark, and Pop
  themes, interactive detail popover (`controllers/plus/worklog_controller.js`)
  with Escape/outside-click handling (repositioned on scroll, closed once its
  block scrolls out of view) and a live current-time hairline drawn in the
  user's profile time zone and hidden once the server's "today" has passed, complete
  `de`/`en` locale keys and named date formats, contract specs
  (`worklog_web_hook_spec.rb`, `tailwind_classes_spec.rb`), request specs, and
  headless Chrome E2E specs.

## 0.15.0 — Sub-task support in REST+ and MCP+

- `Zeitenplus::Tickets::CreateWithExtras` now accepts and validates `parent_id`
  (checking UUID format via `Lalabase::Uuid` and same-project readability via
  `Tickets::ReadableForToken`, refusing malformed input as `parent_invalid` and
  missing, foreign-project, foreign-org, or out-of-reach parents identically as
  `parent_not_found` with no existence leak) and includes `parent_id` in
  `CreateWithExtras.payload` on both REST+ and MCP+. `parent_id` is validated
  before the external-ref replay lookup, and a replay asking for a different
  parent than the stored ticket has is refused as `parent_mismatch`.
- MCP+ `create_ticket_plus` accepts optional `parent_id` for sub-task creation.
- `Zeitenplus::Tickets::SubtasksListing` lists a ticket's direct sub-tasks
  ordered by number with per-child nested `subtasks` counts, parent `progress`
  (reusing `Tickets::SubtaskCountsCache`), `ancestors` (reusing
  `Tickets::Ancestry`), and pagination (`ListPaging`).
- Exposed via `GET /api/plus/v1/tickets/:id/subtasks` and MCP+ `list_subtasks`
  (project-scoped, read-only, appended to `Zeitenplus::Tools::Registry::MCP`),
  both bounded by `current_token.reach` and Pundit `:show?`.

## 0.14.0 — S7.4 start/end in the web time form and lists (R1 §5, §7)

- The core time form gains two optional time inputs (`plus[start_time]`,
  `plus[end_time]`) through the engine's own Stimulus module. Typing both fills
  the duration with their wall-clock difference; leaving either empty changes
  nothing. An edit form prefills the pair from the row the list annotated, or
  from `GET /api/plus/time_sessions/:id/span`.
- Tier A hook: `Organisations::TimeSessionsController.after_action :plus_save_span`
  writes the sidecar after the core `create`/`update` succeeded, only for the
  acting creator. The fields travel under `plus[…]`, so the core strong
  parameters, actor and response are untouched. A pair that disagrees with the
  entry's duration keeps the start and derives the end; a span crossing midnight
  is dropped (R1 §3).
- Session-authenticated read routes (normal login, active membership, tenant and
  `TimeSessionPolicy`, no personal access token):
  `GET /api/plus/time_sessions/:id/span` and
  `GET /api/plus/time_sessions/spans?ids=…`. A foreign or unknown entry is a 404.
- The time list appends `14:00–15:30` beside the duration of every row with a
  span, with ONE batched request per page. Rows without a span stay as they were.
- The engine now has its own `config/importmap.rb` (`controllers/plus/…`) and
  puts `plus/engine/app/javascript` on Sprockets' asset path;
  `Zeitenplus::Boot` draws the map, because the engine's initializers do not
  run. The core's `eagerLoadControllersFrom("controllers")` therefore loads the
  modules in test and production too, not only in development.
## 0.13.0 — S5 time-entry tags, S7.2 booking and reads (R4 §2–3 time part, R1 §3–5)

- `Zeitenplus::TimeSessions::Booking` is the one booking rule of the plus
  surfaces: start/end (`"HH:MM"`, wall clock of the billing day) derive the
  duration, a separately supplied duration must match (`duration_mismatch`),
  an end at or before the start is `end_not_after_start`, a lone start or end
  without the other half and without a duration is `incomplete_time_range`, and
  a start plus a duration derives the end (a derived end past midnight writes
  no span, the S7.1 rule). `duration_missing` stays the core rule. A booking
  with start/end keeps the core `TimeSessions::Booking` and
  `Actors::SaveTimeSession`; the span and the tag list are written in the same
  transaction. An overlapping entry of the same creator on the same day is a
  warning (`warnings: [{code: "overlaps_existing", time_session_id: …}]`), not
  a refusal.
- `POST /api/plus/v1/tickets/:ticket_id/time_sessions` (create: start/end,
  tags, description, occurred_on, duration) and the extended
  `PATCH /api/plus/v1/time_sessions/:id` (start/end, tags) are idempotent,
  Pundit-authorized (ticket `:show?`, session `:create?`/`:update?`) and
  bounded by the token's reach; a billed entry keeps the `billed` guard for
  start/end as for duration. Tags replace the entry's list through
  `Taggable#tag_list=`, normalised like the tag model; `tag_invalid` writes
  nothing.
- `Zeitenplus::TimeSessions::Serializer` adds `tags`, `start_time` and
  `end_time` to every plus time read (list, show, create and update answer).
  `tag=` filtering in the S4 listing already matches taggings on the entry and
  on its ticket and is kept.
- MCP+ `create_time_session_plus` (ticket_id, duration or start/end,
  occurred_on, description, customer_description, tags) and the extended
  `update_time_session`, both token-scoped, record-mode, mutating and appended
  to the Registry; they answer the same row plus `warnings` as REST.
- German and English strings for the new refusals; `plus_version` is 0.10.0.

## 0.12.0 — S7.3 backfill of start/end from descriptions (R1 §6)

- `Zeitenplus::TimeSessions::SpanBackfill` reads a leading
  `HH:MM–HH:MM · ` (en dash or hyphen, optional leading whitespace) from a
  time entry's description and creates the `plus_time_session_spans` row only
  when the parsed range equals the stored duration. The description is never
  rewritten, an entry that already has a span is left alone, and nothing is
  written without `apply`.
- `bin/rails 'plus:time_sessions:backfill_spans[<organisation uuid>,1]'` runs
  it (dry run by default, all organisations when the id is omitted). It prints
  the scanned, matched, mismatched, unparsed, already-has-span and created
  counts; an organisation id that is not a UUID or names no organisation
  aborts. Reads `TimeSession.unscoped`, so soft-deleted entries are covered
  for a later restore.

## 0.11.0 — S3 ticket create with extras (R7)

- `Zeitenplus::Tickets::CreateWithExtras` creates a ticket through the core
  `Actors::SaveTicket` path with its own params: the initial status travels in
  `custom_attributes` (as the web create does), `assignee_ids` through
  SaveTicket's assignment sync. Tags are written by `Tickets::TagChange` inside
  the SAME transaction, so a refused status, assignee, tag or a failed core
  create leaves no ticket, assignment or tag behind.
- Validation reuses the core: `Tickets::Change` parses the status text and the
  assignee list (UUIDs or `"me"`, at most 50), the bulk catalogue's `SetSelect`
  checks the project's status options, `Ticket#assignable_user_ids` checks the
  people, `TagChange` checks the names. Refusals are `status_not_allowed`,
  `assignee_not_allowed` and `tag_invalid`; the surfaces word them from the
  engine's de/en locales.
- `POST /api/plus/v1/projects/:project_id/tickets` accepts the core create fields
  plus `assignee_ids`, `status` and `tags`, is idempotent, Pundit-authorized
  (`:create?` on the built ticket, as the core create) and bounded by the token's
  reach. 201 answers `{id, number, title, status, assignees, tags}`; a project
  outside the token or of another organisation is 404, a read-only token 403.
- MCP+ `create_ticket_plus` (project-scoped, mutating, record-authorized, hidden
  from read-only tokens) shares the same rule and answer.
- `external_refs` (an email Message-ID, an email sender) are accepted on the
  create and stored on the ticket in the same transaction; a value that already
  exists on a ticket of the project answers with that ticket and creates
  nothing (the email pipeline's dedup), and a malformed ref refuses the whole
  create with `external_ref_invalid`.
- Activities, exactly: the ticket gets ONE `created` row, no `status_changed`
  row (the status is part of the insert), and the core `TicketAssignmentSync`
  adds one `assigned` row per assignee — the same rows the web create with
  assignees writes. Tags record no activity, as the core tag write does not.
  A refused call records nothing.

## 0.10.0 — S2 move ticket (R5)

- `Zeitenplus::Tickets::MoveRequest` wraps `Actors::MoveTicket`: it resolves
  the target inside the ticket's organisation and the token's reach, refuses the
  current project before any write, and maps the mover's `has_hierarchy` and
  `conflict` onto the move's vocabulary.
- `GET /api/plus/v1/tickets/:id/move_preflight?target_project_id=…` returns the
  mover's impact without moving.
- `POST /api/plus/v1/tickets/:id/move { target_project_id }` moves the ticket
  (time entries move with it) and answers with the moved ticket, its new number
  and its new project. Idempotent via `Idempotency-Key`. An unreachable or
  unwritable target answers 404, never 403.
- MCP+ `move_ticket` (`ticket_id` or `number`, `target_project_id`, `dry_run`):
  mutating, record-authorized, hidden from read-only tokens; `dry_run: true`
  returns the impact and writes nothing.
## 0.9.0 — S12 engine support for the n8n email pipeline (R8 option A)

- `plus_external_refs` (organisation, polymorphic ticket/post, kind, value;
  unique per organisation + kind + value) and `Zeitenplus::ExternalRef`.
  `GET /api/plus/v1/external_refs?kind=email_message_id&value=…` answers the
  ref and its record, bounded by the token's reach and the reader's policy.
- `POST /api/plus/v1/tickets/:ticket_id/posts` accepts `external_refs` beside
  the core comment fields; the comment itself is written through
  `Posts::Comment`/`Actors::SavePost`. A replayed Message-ID is a no-op.
- `POST /api/plus/v1/posts/:post_id/attachments` attaches one file per request
  through `PostDocument` + `PostDocumentProcessingJob`, with the web upload's
  size and content-type limits and the comment/ticket read+write checks.
- `POST /api/plus/v1/tickets/:ticket_id/email_replies` writes the comment
  marked "sent by email" and enqueues the HMAC-SHA256-signed webhook to
  `PLUS_N8N_EMAIL_WEBHOOK_URL` (`X-Plus-Signature`, `PLUS_WEBHOOK_SECRET`).
  A missing configuration answers 503 `webhook_not_configured` before writing.
  MCP+ `reply_by_email` uses the same rule object.
- `plus_email_routing_rules` (organisation, position, sender/subject pattern,
  project) with ordered GET and admin-guarded POST/PATCH/DELETE; invalid
  patterns and foreign projects answer coded refusals.
- German and English strings; `plus_version` is now 0.9.0.
## 0.8.0 — S6 tag directory, S11 tag rename/merge/delete (R4 §4–5)

- `GET /api/plus/v1/organisations/:id/tags`: every tag of an organisation with
  its usage counts (tickets, time entries, notes, documents) and the sum, by
  name. Bounded by the token's reach and by `TagPolicy::Scope`; a foreign
  organisation is 404.
- `PATCH …/tags/:id` (name) through `Actors::RenameTag`, `POST …/tags/:id/merge`
  (`into:`) through `Actors::MergeTags`, `DELETE …/tags/:id` through the new
  `Zeitenplus::Actors::DestroyTag`, which removes every tagging and records an
  activity with the counts per type. All three need the R9 permission
  (`require_admin_writes!`) and the account-admin TagPolicy.
- MCP+ `list_tags` (read, same rows as REST) plus `rename_tag`, `merge_tags`
  and `delete_tag` (admin, `delete_tag` needs `confirm: true`), sharing
  `Zeitenplus::Tags::Admin` with REST.
## 0.7.0 — S10 status options (R3)

- `Zeitenplus::Actors::SaveTicketAttributeOption`: add or update ONE option of
  a select/multiselect definition (value, de/en labels, hex colour, System
  Functions, optional position) through the model, with coded refusals
  `invalid_system_function`, `invalid_color`, `value_invalid` and
  `option_in_use`. An existing value is updated, so a retry is idempotent.
- `Zeitenplus::Actors::MergeTicketAttributeOption` wraps the core merge actor
  (tickets move, then the source option is removed).
- REST under `/api/plus/v1`: `POST …/ticket_attribute_definitions/:definition_id/options`,
  `PATCH …/options/:value`, `POST …/options/:value/merge` (`{ into: }`). The
  definition is addressed by id or name (`status`); writes need the R9 admin
  grant and `ProjectPolicy#update?`, and carry `Idempotency-Key`.
- MCP+ `upsert_status_option` (with `apply_to_all_projects` and per-project
  results) and `merge_status_option`, both admin-only and mutating.
## 0.6.0 — S7.1 time span sidecar and write interception

- `plus_time_session_spans`: one row per time entry (time_session_id is the
  primary key and a cascading FK), `start_time`/`end_time` as wall-clock
  `time without time zone`; a hard delete removes the span, a soft delete
  keeps it.
- `Zeitenplus::TimeSessionSpan` (inverse of `TimeSession`, end after start,
  `duration_minutes`) and the Tier A `TimeSessionSpanCallbacks` concern,
  installed from `Zeitenplus::Hooks.install!`. Every core write that goes
  through `TimeSession#save` now keeps the span consistent: a duration change
  keeps the start and moves the end; an end past midnight drops the span and
  logs the time entry ID.
- Contract spec pins the core web/REST/MCP/billing write paths and rejects a
  bulk `update_all` that would change a time entry's duration.
- No booking API, read surface or web form yet (S7.2–S7.4).

## 0.5.0 — S4 time entries (R6)

- `Zeitenplus::TimeSessions::Listing` filters `from`, `to`, `project_id`,
  `ticket_id`, `tag`, `creator=me|all`, `billed=true|false|any` and pages (max
  100); visibility is the core `TimeSessions::ViewingScope`, bounded by the
  token's reach, and the answer carries `meta.total_minutes`.
- `GET /api/plus/v1/time_sessions`, `GET …/:id`, `PATCH …/:id` (validated
  through the core `Booking`, saved through `Actors::SaveTimeSession`, billed
  entries refused, a ticket of another project → `use_move_or_rebook`) and
  `DELETE …/:id` (soft delete, billed refused), all idempotent and
  Pundit-authorized with the creator rule of `TimeSessionPolicy`.
- MCP+ `list_time_sessions`, `update_time_session` and `delete_time_session`
  (`confirm: true`), appended to the registry and sharing the same listing and
  write rules as REST.

## 0.4.0 — S1 ticket tags (R4 §1, §3 ticket part)

- `Zeitenplus::Tickets::TagChange`: add and/or remove tag names on one
  ticket, normalised like `Taggable` (lowercase, trimmed, blanks dropped,
  duplicates collapsed) and written through its `tag_list=` — the writer the
  web bulk change uses — so tags, taggings and activities match the web. Invalid
  names (`Tag.name_problem`: blank, comma, over 30 characters) are refused as
  `tag_invalid` before anything is written; adding what exists and removing what
  does not are no-ops.
- `POST /api/plus/v1/tickets/:id/tags` with `{add: [...], remove: [...]}`,
  idempotent and Pundit-authorized: 200 `{data: {id, number, title, tags}}`,
  `tag_invalid` → 422, a ticket out of the token's reach → 404, a read-only
  token → 403.
- MCP+ `set_ticket_tags` (token-scoped, record-authorized) addresses the ticket
  by `ticket_id` or `project_id` + `number` and is hidden from a read-only
  token.
- Known gap: core writes no `Activity` for a tag change (the web bulk change
  does not either), so neither does this rule; the requirement's "activity
  recorded" is not met by the core behaviour it must match.

## 0.3.0 — S9 projects (R2)

- `Zeitenplus::Actors::CreateProject` does what the web create does (save,
  `Projects::DefaultAttributeService`, `Projects::DefaultSmartFolderService`) in
  one transaction; `Zeitenplus::Actors::UpdateProject` writes name and
  description. The core controller stays untouched; a spec compares both results.
- `POST /api/plus/v1/organisations/:organisation_id/projects` (201, the core
  project shape) and `PATCH /api/plus/v1/projects/:id`. Both are R9 admin writes,
  Pundit-authorized and bounded by the token's reach; a project-scoped token may
  not create projects, an organisation outside the reach answers 404.
- MCP+ `create_project` and `update_project`, appended to the registry, admin and
  mutating, with the grant checked again inside the tool.
- Refusals are coded (`name_taken`, `name_invalid`, `project_scoped`), never model
  messages; repeated writes replay through the shared idempotency store.

## 0.2.0 — S8 admin permission (R9)

- `plus_token_permissions` (one row per personal access token, `admin_writes`
  default false) and `Zeitenplus::Permissions.admin_writes?`: true only for a
  write token that is not a device token and holds the grant.
- `bin/rake 'plus:tokens:grant_admin[<id>]'`, `revoke_admin[<id>]` and
  `plus:tokens:list`.
- `GET /api/plus/v1/me` reports the real `admin_writes`; MCP+ hides admin tools
  from tokens without it, immediately after a revoke.
- `Zeitenplus::Api::V1::BaseController#require_admin_writes!` for the
  configuration endpoints of the later steps.

## 0.1.0 — S0.2 engine skeleton and MCP+

- `Zeitenplus::Engine` under `plus/engine/`, booted by
  `config/initializers/zeitenplus.rb` (the fork's only file outside `plus/`).
  `ZEITENPLUS=0` boots upstream behaviour without it.
- `GET /api/plus/v1/me`: the core identity answer plus `plus_version` and
  `admin_writes` (false until S8).
- `POST /api/plus/mcp` (MCP+): every core MCP tool in its pinned order, then
  the plus tools from `Zeitenplus::Tools::Registry::MCP`. Read-only tokens see
  no mutating plus tool; tokens without the plus admin permission see no admin
  tool.
