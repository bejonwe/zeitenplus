# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.10.0 — S5 time-entry tags, S7.2 booking and reads (R4 §2–3 time part, R1 §3–5)

- `LalabasePlus::TimeSessions::Booking` is the one booking rule of the plus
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
- `LalabasePlus::TimeSessions::Serializer` adds `tags`, `start_time` and
  `end_time` to every plus time read (list, show, create and update answer).
  `tag=` filtering in the S4 listing already matches taggings on the entry and
  on its ticket and is kept.
- MCP+ `create_time_session_plus` (ticket_id, duration or start/end,
  occurred_on, description, customer_description, tags) and the extended
  `update_time_session`, both token-scoped, record-mode, mutating and appended
  to the Registry; they answer the same row plus `warnings` as REST.
- German and English strings for the new refusals; `plus_version` is 0.10.0.

## 0.9.0 — S12 engine support for the n8n email pipeline (R8 option A)

- `plus_external_refs` (organisation, polymorphic ticket/post, kind, value;
  unique per organisation + kind + value) and `LalabasePlus::ExternalRef`.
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
  `LalabasePlus::Actors::DestroyTag`, which removes every tagging and records an
  activity with the counts per type. All three need the R9 permission
  (`require_admin_writes!`) and the account-admin TagPolicy.
- MCP+ `list_tags` (read, same rows as REST) plus `rename_tag`, `merge_tags`
  and `delete_tag` (admin, `delete_tag` needs `confirm: true`), sharing
  `LalabasePlus::Tags::Admin` with REST.
## 0.7.0 — S10 status options (R3)

- `LalabasePlus::Actors::SaveTicketAttributeOption`: add or update ONE option of
  a select/multiselect definition (value, de/en labels, hex colour, System
  Functions, optional position) through the model, with coded refusals
  `invalid_system_function`, `invalid_color`, `value_invalid` and
  `option_in_use`. An existing value is updated, so a retry is idempotent.
- `LalabasePlus::Actors::MergeTicketAttributeOption` wraps the core merge actor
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
- `LalabasePlus::TimeSessionSpan` (inverse of `TimeSession`, end after start,
  `duration_minutes`) and the Tier A `TimeSessionSpanCallbacks` concern,
  installed from `LalabasePlus::Hooks.install!`. Every core write that goes
  through `TimeSession#save` now keeps the span consistent: a duration change
  keeps the start and moves the end; an end past midnight drops the span and
  logs the time entry ID.
- Contract spec pins the core web/REST/MCP/billing write paths and rejects a
  bulk `update_all` that would change a time entry's duration.
- No booking API, read surface or web form yet (S7.2–S7.4).

## 0.5.0 — S4 time entries (R6)

- `LalabasePlus::TimeSessions::Listing` filters `from`, `to`, `project_id`,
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

- `LalabasePlus::Tickets::TagChange`: add and/or remove tag names on one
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

- `LalabasePlus::Actors::CreateProject` does what the web create does (save,
  `Projects::DefaultAttributeService`, `Projects::DefaultSmartFolderService`) in
  one transaction; `LalabasePlus::Actors::UpdateProject` writes name and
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
  default false) and `LalabasePlus::Permissions.admin_writes?`: true only for a
  write token that is not a device token and holds the grant.
- `bin/rake 'plus:tokens:grant_admin[<id>]'`, `revoke_admin[<id>]` and
  `plus:tokens:list`.
- `GET /api/plus/v1/me` reports the real `admin_writes`; MCP+ hides admin tools
  from tokens without it, immediately after a revoke.
- `LalabasePlus::Api::V1::BaseController#require_admin_writes!` for the
  configuration endpoints of the later steps.

## 0.1.0 — S0.2 engine skeleton and MCP+

- `LalabasePlus::Engine` under `plus/engine/`, booted by
  `config/initializers/lalabase_plus.rb` (the fork's only file outside `plus/`).
  `LALABASE_PLUS=0` boots upstream behaviour without it.
- `GET /api/plus/v1/me`: the core identity answer plus `plus_version` and
  `admin_writes` (false until S8).
- `POST /api/plus/mcp` (MCP+): every core MCP tool in its pinned order, then
  the plus tools from `LalabasePlus::Tools::Registry::MCP`. Read-only tokens see
  no mutating plus tool; tokens without the plus admin permission see no admin
  tool.
