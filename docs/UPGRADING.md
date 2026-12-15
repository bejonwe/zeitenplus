# Upgrading Upstream

`UPSTREAM_VERSION` is the single source of truth for which upstream release `Dockerfile`, tests, and CI build against.

## Normal upgrade workflow

1. **Bump the pin:** [`.github/workflows/upstream-upgrade.yml`](../.github/workflows/upstream-upgrade.yml)
   checks daily for the newest upstream `20*` release tag, refuses automatic downgrades, and
   opens a pull request updating `UPSTREAM_VERSION` and `Dockerfile` `ARG UPSTREAM_TAG` (or
   update both manually and open a PR). When an open upgrade PR already exists for the target
   tag, the workflow exits without committing or pushing so human fixes and CI checks stay
   intact. Configure an optional `UPGRADE_BOT_TOKEN` repository secret (fine-grained PAT or
   GitHub App token with `Contents: Read and write` and `Pull requests: Read and write`) so bot
   PRs trigger native `pull_request` CI directly; otherwise it falls back to `GITHUB_TOKEN` and
   automatically dispatches `ci.yml` (`full_guards=true`) via `workflow_dispatch` on the new
   branch.
2. **CI decides:** [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) runs:
   * `./script/upstream` to clone the target tag and link `engine/` and `overlay/`
   * `bin/rails db:schema:load zeitenplus:db:migrate` (plus `tailwindcss:build` when uncached)
   * `bundle exec rspec` over `plus/engine/spec` (API, MCP+, unit, contract, migration isolation, Chrome system specs) and the upstream seam guards (`./script/guards`)
   * `bundle exec rubocop` over `engine/` and `overlay/`
   * `guards-full` (4 parallel shards running `../script/guards --full`, triggered automatically on PRs that change `UPSTREAM_VERSION` or via `workflow_dispatch` with `full_guards=true`)
   * `./script/docker_check` (builds `Dockerfile` from the upstream base image at `<tag>`, boots against
     PostgreSQL + Valkey, checks `db:prepare`, `plus_*` tables, `/up`, `/api/plus/v1/me`, and Stimulus assets)
3. **Overlap check:** Read the upstream release notes (`CHANGELOG.md` in that tag). If upstream added
   a feature the engine duplicates, switch the engine to delegate to upstream or retire the duplicate
   path and migrate cleanly.
4. **Merge to `main` and cut a release:** The upgrade PR bumps both `UPSTREAM_VERSION` and `ARG UPSTREAM_TAG` in `Dockerfile`;
   `./script/docker_check` and `./script/release check` fail if the two drift apart. After merging
   an upstream-only bump, cut a patch release with `./script/release prepare patch --upstream-only`
   and tag it per [`docs/VERSIONING.md`](VERSIONING.md). Deployments check out the new release tag
   and rebuild (`docker compose -f compose.yml -f compose.override.yml build --pull && … up -d`),
   together with upstream's `compose.yml` from the same tag.
5. **Private image:** Every green push to `main` (or a manual run) pushes multi-arch
   (`linux/amd64`, `linux/arm64`) images to `ghcr.io/bejonwe/zeitenplus:<tag>-<short_sha>`,
   `:<tag>`, and `:latest`. The package must stay private: a public build of a modified upstream image must
   not carry upstream's name and logo (upstream `TRADEMARKS.md`). `script/ghcr_private_check` runs
   before and after the push and fails the job if the image can be pulled anonymously. Pulling it
   needs `docker login ghcr.io` with a token that has `read:packages`.

## How the engine attaches without core edits

| Concern | Mechanism | Reference |
|---|---|---|
| Boot & toggle | `overlay/config/initializers/zeitenplus.rb`; `ZEITENPLUS=0` disables the engine | `engine/lib/zeitenplus.rb` |
| Rake tasks | `overlay/lib/tasks/zeitenplus.rake` loads `engine/lib/tasks/plus.rake` | [D1](DECISIONS.md#d1--a-second-overlay-file-libtaskszeitenplusrake) |
| Routes & Devise | Mounted via `app.routes.prepend`, engine routes drawn via `app.routes.append` | [D5](DECISIONS.md#d5--defer-engine-route-drawing-to-approutesappend) |
| Migrations | Isolated `MigrationContext` invoked by `zeitenplus:db:migrate` and `db:prepare` | [D4](DECISIONS.md#d4--isolated-migrationcontext-for-plus_-tables) |
| Model / controller hooks | Registered inside `config.to_prepare` in one file; pinned by contract specs | `engine/lib/zeitenplus/hooks.rb` |
| Stimulus / importmap | `engine/config/importmap.rb` + Sprockets precompile list | `engine/lib/zeitenplus/boot.rb` |

## Hook tiers

* **Tier A (additive hooks):** `after_save` concerns on core models, `after_action` filters reading
  separate `plus[...]` params on core controllers, own Stimulus modules, own controllers/views.
* **Tier B (small DOM enhancements):** Stimulus controllers reading stable selectors pinned in
  `engine/spec/contracts/time_span_web_hook_spec.rb`; fail safely when absent.
* **Tier C (forbidden):** Overriding core methods (`prepend` + `super` on core actors/services),
  template precedence overrides, columns on core tables, or SQL triggers on core tables.
