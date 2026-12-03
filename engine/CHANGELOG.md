# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.3.0 — S7.1 time span sidecar and write interception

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
