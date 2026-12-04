# lalabaseplus

An additive Rails engine (`lalabase_plus`) and derived Docker image built on top of
[lalabase](https://github.com/lalabase/lalabase) (`AGPL-3.0-only`).

`lalabaseplus` extends Lalabase with REST endpoints (`/api/plus/v1`), an extended MCP server
(`/api/plus/mcp`, all core tools plus the plus tools), optional wall-clock start/end times on time
entries (`plus_time_session_spans` + web form enhancement), organisation admin APIs behind a
per-token grant, and email/webhook integration hooks — without editing upstream files.

## How it is built

`Dockerfile` layers the engine and two thin overlay files directly onto the published upstream
release image (`FROM ghcr.io/lalabase/lalabase:<tag>`, pinned in [`UPSTREAM_VERSION`](UPSTREAM_VERSION)):

* [`engine/`](engine/) — the `lalabase_plus` Rails engine (controllers, services, models,
  migrations, Stimulus controllers, locales, specs; see [`engine/API.md`](engine/API.md))
* [`overlay/`](overlay/) — `config/initializers/lalabase_plus.rb` (boots the engine unless
  `LALABASE_PLUS=0`) and `lib/tasks/lalabase_plus.rake` (exposes `plus:*` and
  `lalabase_plus:db:migrate` tasks)
* [`Dockerfile`](Dockerfile) — copies `engine/` and `overlay/` onto the upstream image and runs
  `assets:precompile` so the engine's Stimulus controllers are included in the importmap

## Running with Docker Compose

1. Grab `compose.yml` and `.env.docker.example` from the matching upstream Lalabase release tag
   listed in [`UPSTREAM_VERSION`](UPSTREAM_VERSION).
2. Copy [`compose.override.example.yml`](compose.override.example.yml) to `compose.override.yml`
   next to `compose.yml`.
3. Configure `.env` per upstream's instructions, optionally adding:
   * `LALABASE_PLUS_VERSION` (image tag, e.g. `2026.12.1`)
   * `PLUS_N8N_EMAIL_WEBHOOK_URL` and `PLUS_WEBHOOK_SECRET` (only if using outbound signed email
     webhooks)
4. Start the stack:
   ```sh
   docker compose -f compose.yml -f compose.override.yml pull
   docker compose -f compose.yml -f compose.override.yml up -d
   ```
   The entrypoint runs `db:prepare`, which invokes `lalabase_plus:db:migrate` automatically. You can
   also run `docker compose exec web ./bin/rails lalabase_plus:db:migrate` explicitly at any time.

To bisect an issue against untouched upstream behaviour without changing images, set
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

Licensed under `AGPL-3.0-only` — see [`LICENSE`](LICENSE).
