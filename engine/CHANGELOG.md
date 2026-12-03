# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## Unreleased — S4 time entry list, read, update, delete (R6)

- `GET /api/plus/v1/time_sessions`: filterable list (`from`, `to`, `project_id`,
  `ticket_id`, `tag`, `creator=me|all`, `billed=true|false|any`, `page`,
  `per_page` max 100) through `LalabasePlus::TimeSessions::Listing`. Visibility
  is the core's own: `PersonalAccessToken#reach` for the token boundary and
  `TimeSessions::ViewingScope` per organisation for all / own / none. Rows use
  `TimeSessions::Serializer`; `meta.total_minutes` covers the whole filtered set.
- `GET /api/plus/v1/time_sessions/:id`, `PATCH` and `DELETE`: reach-bounded
  lookup (another organisation or project answers 404), `TimeSessionPolicy` for
  the creator rule, billed entries refused with `billed`, updates through
  `LalabasePlus::TimeSessions::Amendment` (core `TimeSessions::Booking` parsing,
  `Actors::SaveTimeSession` writing; a ticket of another project refuses with
  `use_move_or_rebook`), delete as a soft delete. Both writes are idempotent.
- MCP+ `list_time_sessions`, `update_time_session`, `delete_time_session`
  (the last requires `confirm: true`), appended to the plus registry. The two
  writes are hidden from read-only tokens; every record is authorized through
  `TimeSessionPolicy` under its own tenant.

## 0.1.0 — S0.2 engine skeleton and MCP+

- `LalabasePlus::Engine` under `plus/engine/`, booted by
  `config/initializers/lalabase_plus.rb` (the fork's only file outside `plus/`).
  `LALABASE_PLUS=0` boots upstream behaviour without it.
- `GET /api/plus/v1/me`: the core identity answer plus `plus_version` and
  `admin_writes` (false until S8).
- `POST /api/plus/mcp` (MCP+): every core MCP tool in its pinned order, then
  the plus tools from `LalabasePlus::Tools::Registry::MCP` (empty until S1).
  Read-only tokens see no mutating plus tool; tokens without the plus admin
  permission see no admin tool.
