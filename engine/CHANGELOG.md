# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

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
  the plus tools from `LalabasePlus::Tools::Registry::MCP` (empty until S1).
  Read-only tokens see no mutating plus tool; tokens without the plus admin
  permission see no admin tool.
