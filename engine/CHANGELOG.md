# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.3.0 — S10 status options (R3)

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
  the plus tools from `LalabasePlus::Tools::Registry::MCP` (empty until S1).
  Read-only tokens see no mutating plus tool; tokens without the plus admin
  permission see no admin tool.
