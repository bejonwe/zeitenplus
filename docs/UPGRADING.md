# Upgrading Upstream Lalabase

`UPSTREAM_VERSION` is the single source of truth for which [lalabase](https://github.com/lalabase/lalabase)
release `Dockerfile`, tests, and CI build against.

## Normal upgrade workflow

1. **Bump one line:** [`.github/workflows/upstream-upgrade.yml`](../.github/workflows/upstream-upgrade.yml)
   checks daily for the newest upstream `20*` release tag and opens a pull request updating only
   `UPSTREAM_VERSION` (or update `UPSTREAM_VERSION` manually and open a PR).
2. **CI decides:** [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs:
   * `./script/upstream` to clone the target tag and link `engine/` and `overlay/`
   * `bin/rails db:schema:load && bin/rails lalabase_plus:db:migrate`
   * `bundle exec rspec plus/engine/spec` (API, MCP+, unit, contract, migration isolation, Chrome system specs)
   * `bundle exec rubocop` over `engine/` and `overlay/`
   * `../script/guards` (upstream's own curated guard suite on the linked tree)
   * `./script/docker_check` (builds `Dockerfile` `FROM ghcr.io/lalabase/lalabase:<tag>`, boots against
     PostgreSQL + Valkey, checks `db:prepare`, `plus_*` tables, `/up`, `/api/plus/v1/me`, and Stimulus assets)
3. **Overlap check:** Read the upstream release notes (`CHANGELOG.md` in that tag). If upstream added
   a feature the engine duplicates, switch the engine to delegate to upstream or retire the duplicate
   path and migrate cleanly.
4. **Merge to `main`:** The upgrade PR also bumps `ARG LALABASE_TAG` in `Dockerfile`;
   `./script/docker_check` fails if the two drift apart. Deployments pull the new commit and rebuild
   (`docker compose -f compose.yml -f compose.override.yml build --pull && … up -d`), together with
   upstream's `compose.yml` from the same tag.
5. **Private image:** Every green push to `main` (or a manual run) pushes multi-arch
   (`linux/amd64`, `linux/arm64`) images to `ghcr.io/bejonwe/zeitenplus:<tag>-<short_sha>`,
   `:<tag>`, and `:latest`. The package must stay private: a public build of modified Lalabase must
   not carry the Lalabase name and logo (upstream `TRADEMARKS.md`). `script/ghcr_private_check` runs
   before and after the push and fails the job if the image can be pulled anonymously. Pulling it
   needs `docker login ghcr.io` with a token that has `read:packages`.

## How the engine attaches without core edits

| Concern | Mechanism | Reference |
|---|---|---|
| Boot & toggle | `overlay/config/initializers/lalabase_plus.rb`; `LALABASE_PLUS=0` disables the engine | `engine/lib/lalabase_plus.rb` |
| Rake tasks | `overlay/lib/tasks/lalabase_plus.rake` loads `engine/lib/tasks/plus.rake` | [D1](DECISIONS.md#d1--a-second-overlay-file-libtaskslalabase_plusrake) |
| Routes & Devise | Mounted via `app.routes.prepend`, engine routes drawn via `app.routes.append` | [D5](DECISIONS.md#d5--defer-engine-route-drawing-to-approutesappend) |
| Migrations | Isolated `MigrationContext` invoked by `lalabase_plus:db:migrate` and `db:prepare` | [D4](DECISIONS.md#d4--isolated-migrationcontext-for-plus_-tables) |
| Model / controller hooks | Registered inside `config.to_prepare` in one file; pinned by contract specs | `engine/lib/lalabase_plus/hooks.rb` |
| Stimulus / importmap | `engine/config/importmap.rb` + Sprockets precompile list | `engine/lib/lalabase_plus/boot.rb` |

## Hook tiers

* **Tier A (additive hooks):** `after_save` concerns on core models, `after_action` filters reading
  separate `plus[...]` params on core controllers, own Stimulus modules, own controllers/views.
* **Tier B (small DOM enhancements):** Stimulus controllers reading stable selectors pinned in
  `engine/spec/contracts/time_span_web_hook_spec.rb`; fail safely when absent.
* **Tier C (forbidden):** Overriding core methods (`prepend` + `super` on core actors/services),
  template precedence overrides, columns on core tables, or SQL triggers on core tables.
