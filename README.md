# Zeiten+ for Lalabase

**Zeiten+** (`zeitenplus`) is an unofficial extension for [Lalabase](https://github.com/lalabase/lalabase)
(`AGPL-3.0-only`): an additive Rails engine (`lalabase_plus`) plus a Dockerfile that layers it onto
the official Lalabase release image.

Zeiten+ adds REST endpoints (`/api/plus/v1`), an extended MCP server (`/api/plus/mcp`, all core
tools plus the plus tools), optional wall-clock start/end times on time entries
(`plus_time_session_spans` + web form enhancement), organisation admin APIs behind a per-token
grant, and email/webhook integration hooks — without editing upstream files.

> Zeiten+ is not affiliated with, endorsed by or supported by the Lalabase project or
> gboyke solutions UG. Lalabase is a registered trademark of gboyke solutions UG; see upstream's
> [TRADEMARKS.md](https://github.com/lalabase/lalabase/blob/main/TRADEMARKS.md). Identifiers such
> as `LalabasePlus`, `lalabase_plus` and `/api/plus` are code names, not product names.

## How it is built

`Dockerfile` layers the engine and two thin overlay files directly onto the published upstream
release image (`FROM ghcr.io/lalabase/lalabase:<tag>`; the default `ARG LALABASE_TAG` always equals
[`UPSTREAM_VERSION`](UPSTREAM_VERSION)):

* [`engine/`](engine/) — the `lalabase_plus` Rails engine (controllers, services, models,
  migrations, Stimulus controllers, locales, specs; see [`engine/API.md`](engine/API.md))
* [`overlay/`](overlay/) — `config/initializers/lalabase_plus.rb` (boots the engine unless
  `LALABASE_PLUS=0`) and `lib/tasks/lalabase_plus.rake` (exposes `plus:*` and
  `lalabase_plus:db:migrate` tasks)
* [`Dockerfile`](Dockerfile) — copies `engine/` and `overlay/` onto the upstream image and runs
  `assets:precompile` so the engine's Stimulus controllers are included in the importmap

## Deploying with Docker Compose

There is no public Zeiten+ image. You build it yourself from this repository; the build pulls the
official upstream image and adds the engine on top. (CI pushes a private image to GHCR for the
maintainer's own deployments; it is not available to others.)

1. Get upstream's `compose.yml` and `.env.docker.example` from the Lalabase release tag listed in
   [`UPSTREAM_VERSION`](UPSTREAM_VERSION), and configure `.env` per upstream's instructions.
2. Clone this repository next to `compose.yml` and copy the override:
   ```sh
   git clone https://github.com/bejonwe/zeitenplus.git
   cp zeitenplus/compose.override.example.yml compose.override.yml
   ```
3. Optionally add to `.env`:
   * `ZEITENPLUS_SRC` — path or git URL of this repository (default `./zeitenplus`)
   * `PLUS_N8N_EMAIL_WEBHOOK_URL` and `PLUS_WEBHOOK_SECRET` (only for outbound signed email webhooks)
4. Build and start:
   ```sh
   docker compose -f compose.yml -f compose.override.yml build --pull
   docker compose -f compose.yml -f compose.override.yml up -d
   ```
   The entrypoint runs `db:prepare`, which invokes `lalabase_plus:db:migrate` automatically. You can
   also run `docker compose exec web ./bin/rails lalabase_plus:db:migrate` explicitly at any time.

To update, `git -C zeitenplus pull`, switch upstream's `compose.yml` to the new
`UPSTREAM_VERSION` tag, read upstream's upgrade notes, then repeat step 4.

Without Compose: `docker build -t zeitenplus:local .` builds the same image.

To bisect an issue against untouched upstream behaviour without rebuilding, set
`LALABASE_PLUS=0` in `.env` and restart.

## Rake tasks

```sh
# Grant/revoke organisation admin writes for a personal access token
bin/rails 'plus:tokens:grant_admin[<token_uuid>]'
bin/rails 'plus:tokens:revoke_admin[<token_uuid>]'
bin/rails 'plus:tokens:list'

# Backfill start/end spans from leading "HH:MM-HH:MM · " prefixes in descriptions
bin/rails 'plus:time_sessions:backfill_spans'                  # dry run
bin/rails 'plus:time_sessions:backfill_spans[<org_uuid>,1]'     # apply

# Run pending engine migrations (also invoked automatically by db:prepare)
bin/rails lalabase_plus:db:migrate
```

## Development & testing

See [`engine/CONVENTIONS.md`](engine/CONVENTIONS.md) and [`docs/UPGRADING.md`](docs/UPGRADING.md):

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
./script/docker_check
```

## License

Copyright (C) 2026 Jonathan Weber.

Zeiten+ is free software, licensed under the GNU Affero General Public License, version 3 only
(`AGPL-3.0-only`) — see [`LICENSE`](LICENSE). It is a work based on Lalabase, which is licensed
under the same terms. If you run a modified version as a network service, the AGPL requires you to
offer its source code to its users.
