# API and MCP+ surface

Everything below lives in the engine and is bounded by the personal access token's reach
(organisations and, where limited, projects). Reads and writes carry the same coded refusals as
the core API; every write is idempotent (`Idempotency-Key` on REST, `idempotency_key` on MCP+).

## REST — `/api/plus/v1`

| Method | Path | What |
|---|---|---|
| GET | `/me` | The core identity answer plus `plus_version` and `admin_writes`. |
| POST | `/tickets/:id/tags` | Add/remove tag names on one ticket. |
| GET | `/tickets/:id/move_preflight?target_project_id=` | Preview the impact of moving a ticket. |
| POST | `/tickets/:id/move` | Move a ticket to another project. |
| GET | `/tickets/:id/subtasks` | List direct sub-tasks, progress counts, and ancestor trail (paginated). |
| POST | `/projects/:project_id/tickets` | Create a ticket with `parent_id` (sub-tasks), assignees, status, tags and external refs. |
| GET | `/time_sessions` | List time entries with date, project, ticket, tag, creator and billed filters. |
| GET | `/time_sessions/:id` | One time entry. |
| PATCH | `/time_sessions/:id` | Update a time entry, incl. start/end and tags. |
| DELETE | `/time_sessions/:id` | Soft-delete a time entry. |
| POST | `/tickets/:ticket_id/time_sessions` | Book time with start/end and tags. |
| POST | `/time_sessions/bill` | Put time entries into the Abrechnung of one invoice number and mark it billed (admin; see below). |
| POST | `/organisations/:organisation_id/projects` | Create a project with the web's defaults (admin). |
| PATCH | `/projects/:id` | Rename a project / change its description (admin). |
| POST | `/projects/:project_id/ticket_attribute_definitions/:definition_id/options` | Add a select option (admin). |
| PATCH | `/projects/:project_id/ticket_attribute_definitions/:definition_id/options/:value` | Update a select option (admin). |
| POST | `/projects/:project_id/ticket_attribute_definitions/:definition_id/options/:value/merge` | Merge a select option (admin). |
| GET | `/organisations/:organisation_id/tags` | The tag directory with usage counts. |
| PATCH | `/organisations/:organisation_id/tags/:id` | Rename a tag (admin). |
| POST | `/organisations/:organisation_id/tags/:id/merge` | Merge two tags (admin). |
| DELETE | `/organisations/:organisation_id/tags/:id` | Delete a tag and its taggings (admin). |
| GET | `/external_refs?kind=&value=` | The ticket/comment behind an external id. |
| POST | `/tickets/:ticket_id/posts` | Comment with external refs. |
| POST | `/posts/:post_id/attachments` | Attach one file to a comment. |
| POST | `/tickets/:ticket_id/email_replies` | Comment marked "sent by email" + signed webhook. |
| GET/POST/PATCH/DELETE | `/organisations/:organisation_id/email_routing_rules` | Ordered sender/subject → project rules (writes are admin). |

"admin" means the token needs the `admin_writes` grant (`bin/rake 'plus:tokens:grant_admin[<id>]'`) **and**
the user's own Pundit permission.

## MCP+ — `POST /api/plus/mcp`

Every core MCP tool, in its pinned order, followed by:

| Tool | Kind | What |
|---|---|---|
| `set_ticket_tags` | write | Add/remove tag names on a ticket. |
| `move_ticket` | write | Move a ticket; `dry_run` answers the impact. |
| `list_time_sessions` | read | The same listing as `GET /time_sessions`. |
| `update_time_session` | write | Update a time entry, incl. start/end and tags. |
| `delete_time_session` | write | Soft-delete; needs `confirm: true`. |
| `create_project` | admin write | Create a project with the web's defaults. |
| `update_project` | admin write | Rename a project / change its description. |
| `upsert_status_option` | admin write | Add/update one status option; `apply_to_all_projects`. |
| `merge_status_option` | admin write | Merge one status option into another. |
| `list_tags` | read | The tag directory with usage counts. |
| `rename_tag` | admin write | Rename a tag. |
| `merge_tags` | admin write | Merge two tags. |
| `delete_tag` | admin write | Delete a tag; needs `confirm: true`. |
| `reply_by_email` | write | Comment marked "sent by email" + signed webhook. |
| `create_ticket_plus` | write | Create a ticket with `parent_id` (sub-tasks), assignees, status, tags and external refs. |
| `create_time_session_plus` | write | Book time with start/end and tags. |
| `list_subtasks` | read | List direct sub-tasks, progress counts, and ancestor trail for a ticket (`ticket_id` or `number`). |
| `bill_time_sessions` | admin write | The same billing as `POST /time_sessions/bill`; `dry_run` answers what it would do. |

A read-only token sees no mutating tool; a token without the `admin_writes` grant sees no admin tool.

## Billing time entries — `POST /time_sessions/bill` and `bill_time_sessions`

One rule (`Zeitenplus::TimeSessions::Billing`) behind both surfaces: same input, same answer
body, same refusal codes. It writes through the web's own actors (create or assign the
Abrechnung, then mark it billed), all-or-nothing in one transaction. Both need a write token with
the `admin_writes` grant, and the token's user must be Admin or Finance (Buchhaltung) in the
organisation; a non-admin Finance user bills only their own entries, as in the web.

**Input** (JSON body on REST, tool arguments on MCP+)

| Key | | |
|---|---|---|
| `invoice_number` | required | Trimmed, 1–64 characters, no whitespace or control character inside. |
| `time_session_ids` | required | 1–500 distinct time entry UUIDs. |
| `name` | optional | Name of a NEW Abrechnung (≤ 255 characters); defaults to the invoice number. |
| `billed_on` | optional | `YYYY-MM-DD`; defaults to today in the token user's profile time zone. |
| `dry_run` | optional | `true` answers what would happen and writes nothing. |
| `move_from_other_groups` | optional | `true` moves entries out of another unbilled Abrechnung. |

**Rules**, in order:

1. Every id must name an entry inside the token's reach that the user may see in the time list
   (not soft-deleted), else `sessions_not_found` (a count only, no ids).
2. All entries belong to one organisation, else `mixed_organisations`.
3. Rights as in the web: the time list, `TimeSessionGroupPolicy#mark_as_billed?` (`create?` for a
   new Abrechnung), only own entries for a non-admin. A denial is the usual rights answer.
4. An entry billed under another invoice refuses with `sessions_billed`. An entry in another,
   unbilled Abrechnung refuses with `sessions_in_other_group` unless `move_from_other_groups`.
5. The Abrechnung is found by organisation and invoice number:
   * none: create, assign, mark billed — `created_and_billed`;
   * unbilled: assign, mark billed — `assigned_and_billed`; its other entries are billed with it
     and listed in `other_session_ids`;
   * billed and holding every requested entry: nothing is written — `already_billed` (a re-run);
   * billed without some requested entry: `invoice_already_billed`.
6. `dry_run: true` answers `would_create_and_bill`, `would_assign_and_bill` or `already_billed`.

**Answer** (200; on REST the body itself, on MCP+ the tool's JSON text):

```json
{
  "action": "created_and_billed",
  "dry_run": false,
  "billing": { "id": "…", "name": "RE-2026-1578", "invoice_number": "RE-2026-1578", "billed": true,
               "billed_at": "2026-12-17", "time_session_count": 2, "total_minutes": 90 },
  "other_session_ids": [],
  "time_sessions": [ { "id": "…", "billed": true, "invoice_number": "RE-2026-1578", "billing_id": "…", "…": "…" } ]
}
```

`billing.id` is `null` on a dry run that would create the Abrechnung; a dry run's `billing` is the
projection, its `time_sessions` the current rows. `time_sessions` holds one row of
`GET /time_sessions` per requested id, in the order given.

**Refusals** (REST 422 with `code: refused` and `reason`; MCP+ `lalabase/code: refused` and
`lalabase/reason`): `invalid_invoice_number`, `invalid_time_session_ids`, `invalid_name`,
`invalid_billed_on`, `invalid_flag`, `mixed_organisations`, `sessions_billed`,
`sessions_in_other_group`, `invoice_already_billed`, `group_outside_reach`, `concurrent_change`
(another write got there first; ask again). `sessions_not_found` is REST 404 / MCP+ `not_found`
with that reason. Rights: REST 403 `admin_required` (no grant) or `forbidden`; MCP+ hides the
tool without the grant and answers `forbidden`. No refusal text repeats a caller value.

## Session routes (browser, not token)

| Method | Path | What |
|---|---|---|
| GET | `/api/plus/time_sessions/:id/span` | The start/end of one entry for the edit form. |
| GET | `/api/plus/time_sessions/spans?ids=…` | The start/end of one page of entries for the list. |
| GET | `/api/plus/time_sessions/active` | List the signed-in user's running work timers and bookable projects. |
| POST | `/api/plus/time_sessions/active` | Start an in-progress work timer on a project, ticket, or meeting. |
| PATCH | `/api/plus/time_sessions/active/:id` | Update a running work timer's start time, description, or tags. |
| DELETE | `/api/plus/time_sessions/active/:id` | Discard a running work timer without booking time. |
| POST | `/api/plus/time_sessions/active/:id/finish` | Book a time entry (with optional span and tags) and clear the active timer atomically. |
