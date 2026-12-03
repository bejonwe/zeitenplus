# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## Unreleased — S2 move ticket (R5)

- `LalabasePlus::Tickets::MoveRequest` wraps `Actors::MoveTicket`: it resolves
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
