# Changelog — lalabase_plus engine

Newest first. One entry per plan step (plus/IMPLEMENTATION_PLAN.md).

## 0.3.0 — S12 engine support for the n8n email pipeline (R8 option A)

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
- German and English strings; `<plus_version>` is now 0.3.0.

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
