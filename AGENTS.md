# Repository Guidelines

`zeitenplus` (Zeiten+) holds only the `zeitenplus` Rails engine (`engine/`), the two thin overlay files
(`overlay/`), the derived `Dockerfile`, and test/CI tooling. Upstream source is never
committed here; `./script/upstream` checks out the tag in `UPSTREAM_VERSION` into `./upstream`
(gitignored) and symlinks `engine/` and `overlay/` into place.

## Rules for changes

1. **Zero core edits.** Never modify files inside `upstream/` or add core overrides. All features
   live inside `engine/`.
2. **Reuse core primitives.** Writes call core `Actors::*` and rule objects (`TimeSessions::Booking`,
   `Tickets::Change`); REST and MCP+ share one engine rule object per operation; writes are
   `idempotent` and Pundit-authorized; lookups respect `current_token.reach` and return 404 for
   records outside reach.
3. **Engine migrations stay isolated.** Never edit `upstream/db/schema.rb` or append `engine/db/migrate`
   to `app.config.paths['db/migrate']`. Engine migrations run through `Zeitenplus::Boot.migrate!` /
   `zeitenplus:db:migrate` (and `db:prepare`'s task enhancement) so `assume_migrated_upto_version`
   on fresh databases never skips `plus_*` tables.
4. **Add to MCP+ conservatively.** Append new tool classes at the end of
   `Zeitenplus::Tools::Registry::MCP` and never collide with core tool names.
5. **Tailwind limitation.** Upstream's Tailwind build does not scan `engine/`. Only use CSS classes
   in engine JavaScript/views that upstream already ships.
6. **Pin contract specs.** Every Tier A/B hook into core models, controllers, DOM selectors, or MCP
   lists must have a contract spec in `engine/spec/contracts/` that fails if upstream changes the
   surface.
7. **Keep version untouched on feature PRs.** Add user-facing changes under `## [Unreleased]` in
   root `CHANGELOG.md` and leave `engine/lib/zeitenplus/version.rb` untouched until cutting a
   release (`./script/release prepare`; see `docs/VERSIONING.md`).

## Verification before committing

```sh
./script/gate
```

Use `./script/test <spec_path>` for fast targeted RSpec runs (SimpleCov off by default; set
`COVERAGE=1` to generate coverage). Run `./script/gate --full-guards` (or `../script/guards --full`
inside the test container) when bumping `UPSTREAM_VERSION`.
