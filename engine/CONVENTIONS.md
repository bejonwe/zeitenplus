# Working in the `lalabase_plus` engine

Read [README.md](../README.md) and [docs/UPGRADING.md](../docs/UPGRADING.md) first. This file is
the short reference for engine code inside `engine/`.

## The rule that outranks the others

**Never edit upstream files.** All additive code lives in `engine/`, booted via the two thin files
in `overlay/` (`config/initializers/lalabase_plus.rb` and `lib/tasks/lalabase_plus.rake`).

Reuse core behaviour by calling it: actors (`app/services/actors/`), policies, rule objects
(`TimeSessions::Booking`, `Tickets::Change`), serializers, `Api::V1::BaseController`,
`Lalabase::Tools::Base`. Copy the shape of the closest core pattern, not the code.

## Layout

```text
engine/
  app/controllers/lalabase_plus/api/v1/…     REST controllers (mount: /api/plus/v1/…)
  app/controllers/lalabase_plus/api/mcp_controller.rb
  app/services/lalabase_plus/…               actors, rule objects, listings
  app/services/lalabase_plus/tools/…          MCP+ tools (subclass LalabasePlus::Tools::Base)
  app/services/lalabase_plus/tools/registry.rb   append new tool classes at the end of MCP
  app/models/lalabase_plus/…                 plus_* models
  config/routes.rb                            engine routes
  config/locales/{de,en}.yml                  every user-facing string, both languages
  db/migrate/                                 plus_* tables, isolated MigrationContext
  lib/lalabase_plus/hooks.rb                  every tier A hook, with a contract spec
  spec/…                                      request, tool, unit, migration and contract specs
  CHANGELOG.md                                engine release notes
```

## One rule, two surfaces

A write has ONE object that decides and persists (pattern: `Tickets::Change`,
`TimeSessions::Booking`). The REST controller and the MCP+ tool both call it; neither contains
business rules. Refusal codes are defined once on that object and returned as
`Api::V1::ErrorBody`/`Lalabase::Tools::Result` codes — never exception text and never caller
values echoed back.

Writes go through `Actors::*`. Every REST write is `idempotent :action` and Pundit-authorized;
every MCP write goes through `Mcp::ToolCall` (`mutating?`, project/token scope, idempotency).

## Authorization and reach

* REST: inherit `LalabasePlus::Api::V1::BaseController`; it provides token auth, the read-only
  write gate, Pundit verification, idempotency and the shared error body.
* Every lookup is bounded by `current_token.reach` (the token's organisations and projects) and by
  the actor's Pundit policy. A record outside either answers 404, never 403.
* MCP+: a plus tool subclasses `LalabasePlus::Tools::Base`. Declare `scope_mode` (`:project` or
  `:token`), `mutating?`, `authorization_mode` (`:record` for single records calling `authorize!`,
  or `scoped_by_policy!` for lists) and `admin?` for organisation admin tools.

## Tests (Docker, no local Ruby)

`script/upstream` clones upstream at `UPSTREAM_VERSION` into `./upstream` (gitignored) and links
`engine/` and `overlay/` into place:

```sh
./script/upstream
docker compose -f dev/docker-compose.test.yml build
docker compose -f dev/docker-compose.test.yml up -d db redis
docker compose -f dev/docker-compose.test.yml run --rm test bash -lc '
  npm ci --ignore-scripts && npm run copy:fonts &&
  bin/rails db:drop db:create db:schema:load && bin/rails lalabase_plus:db:migrate &&
  bin/rails tailwindcss:build &&
  bundle exec rspec plus/engine/spec
'
```

RuboCop and upstream guards:

```sh
docker compose -f dev/docker-compose.test.yml run --rm test \
  bundle exec rubocop plus/engine config/initializers/lalabase_plus.rb lib/tasks/lalabase_plus.rake
docker compose -f dev/docker-compose.test.yml run --rm test ../script/guards
```

Specs first (or together with the code): request specs for REST, tool specs for MCP+, unit
specs for the rule object. Contract specs pin upstream assumptions so an upstream upgrade PR fails
loudly if anything shifts.

## Migrations

* Only `plus_*` tables. Never a column on a core table.
* Use a unique timestamp greater than the existing migrations (`20261203120000`+).
* Engine migrations run via `bin/rails lalabase_plus:db:migrate` (and automatically at the end of
  `db:prepare`), completely outside `config.paths['db/migrate']` and without modifying `db/schema.rb`.
