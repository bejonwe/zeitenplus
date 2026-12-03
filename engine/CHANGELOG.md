# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.3.0 — S6 tag directory, S11 tag rename/merge/delete (R4 §4–5)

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
