# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.2.0 — S1 ticket tags (R4 §1, §3 ticket part)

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
