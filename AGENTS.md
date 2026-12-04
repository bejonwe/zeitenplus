# Repository Guidelines

`zeitenplus` (Zeiten+ for Lalabase) holds only the `lalabase_plus` Rails engine (`engine/`), the two thin overlay files
(`overlay/`), the derived `Dockerfile`, and test/CI tooling. Upstream Lalabase source is never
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
   to `app.config.paths['db/migrate']`. Engine migrations run through `LalabasePlus::Boot.migrate!` /
   `lalabase_plus:db:migrate` (and `db:prepare`'s task enhancement) so `assume_migrated_upto_version`
   on fresh databases never skips `plus_*` tables.
4. **Add to MCP+ conservatively.** Append new tool classes at the end of
   `LalabasePlus::Tools::Registry::MCP` and never collide with core tool names.
5. **Tailwind limitation.** Upstream's Tailwind build does not scan `engine/`. Only use CSS classes
   in engine JavaScript/views that upstream already ships.
6. **Pin contract specs.** Every Tier A/B hook into core models, controllers, DOM selectors, or MCP
   lists must have a contract spec in `engine/spec/contracts/` that fails if upstream changes the
   surface.

## Verification before committing

```sh
docker compose -f dev/docker-compose.test.yml run --rm test bash -lc '
  bundle exec rspec plus/engine/spec &&
  bundle exec rubocop plus/engine config/initializers/lalabase_plus.rb lib/tasks/lalabase_plus.rake &&
  ../script/guards &&
  git diff --exit-code db/schema.rb
'
./script/docker_check
```
