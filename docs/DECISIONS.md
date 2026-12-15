# Architecture Decisions

## D1 — A second overlay file: `lib/tasks/zeitenplus.rake`

The engine is required from `config/initializers/zeitenplus.rb`, not from the `Gemfile`, so
Rails never adds it to `Rails.application.railties`. Rake's `load_tasks` therefore never discovers
`plus/engine/lib/tasks` automatically.

`overlay/lib/tasks/zeitenplus.rake` is one additive file that loads `plus/engine/lib/tasks/plus.rake`.
Like the initializer, it edits no upstream file and cannot conflict on upgrades.

## D2 — Engine paths wired by `Zeitenplus::Boot`

Rails builds its railtie initializer chain before `config/initializers` runs, so an engine required
there never receives `:set_autoload_paths`, `:add_routing_paths`, `:add_locales`, or
`:add_to_prepare_blocks`. `Zeitenplus::Boot` wires autoload/eager-load paths, locales, view paths,
Sprockets/importmap assets, route mounting, and `to_prepare` hooks explicitly.
`engine/spec/boot_spec.rb` pins each step.

## D3 — Move from a full fork to an engine + derived Docker image repo

Decided 2026-12-03. Maintaining a full fork required rebasing onto every upstream release,
regenerating `db/schema.rb`, disabling upstream workflows, and building full source images from scratch.

The single optimization criterion is **upstream upgrade effort**:

* This repository stores only `engine/`, `overlay/`, `Dockerfile`, and test/CI scripts.
* `Dockerfile` builds from the upstream base image (`ARG UPSTREAM_TAG`) using `UPSTREAM_VERSION` and
  only recompiles assets for the engine's Stimulus controllers.
* Upgrading upstream is a one-line PR changing `UPSTREAM_VERSION`, verified automatically by CI.
* Internal planning docs, customer-specific examples, and standalone n8n workflows live outside this
  repository.

## D4 — Isolated `MigrationContext` for `plus_*` tables

On a fresh database, `bin/rails db:prepare` loads upstream's `db/schema.rb` and calls
`assume_migrated_upto_version(schema_version)` across every directory in
`Rails.application.config.paths['db/migrate']`. Once an upstream release has a `db/schema.rb`
version newer than the `plus_*` migration timestamps (`20261203…`), including `engine/db/migrate` in
`config.paths['db/migrate']` would mark the plus migrations as run without creating their tables.

`Zeitenplus::Boot` deliberately leaves `config.paths['db/migrate']` untouched and runs engine
migrations through its own `ActiveRecord::MigrationContext` backed by a dedicated
`plus_schema_migrations` table (`Zeitenplus::SchemaMigration`) via `bin/rails zeitenplus:db:migrate`
(automatically appended to `db:prepare` via `Rake::Task['db:prepare'].enhance`). Before `db:migrate`
and `db:prepare` run, `zeitenplus:db:reconcile_legacy_versions` migrates legacy `plus_*` version
entries out of `schema_migrations` into `plus_schema_migrations` so colliding upstream timestamps
(such as `20261208120000`) remain free for upstream migrations on existing production databases.
`engine/spec/migrations/fresh_database_prepare_spec.rb` guards against regression.

## D5 — Defer engine route drawing to `app.routes.append`

Calling `Zeitenplus::Engine.routes.draw` eagerly inside `config.after_initialize` triggers
`Devise::RouteSet#finalize!` before `config/routes.rb` calls `devise_for :users` in lazy-route
environments (`test` and `development`), permanently setting `Devise`'s warden-configured flag with
empty `Devise.mappings` and skipping `:user` session serialization.

`Zeitenplus::Boot.mount_after_initialize` registers `mount engine => '/api/plus'` via
`app.routes.prepend` and draws the engine's routes via `app.routes.append`, using `load` so route
reloads redraw cleanly after `devise_for :users` runs.
