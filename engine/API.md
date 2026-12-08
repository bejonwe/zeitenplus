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

A read-only token sees no mutating tool; a token without the `admin_writes` grant sees no admin tool.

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
