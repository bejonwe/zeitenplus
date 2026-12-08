# Versioning and Release Process

Zeiten+ uses **two-axis versioning** so every release explicitly identifies both the Zeiten+
feature/fix version and the exact upstream Lalabase release it layers onto.

## The two axes

1. **Zeiten+ version (`Zeitenplus::VERSION`):**
   * **Format:** Semantic Versioning (`MAJOR.MINOR.PATCH`, git tags `vMAJOR.MINOR.PATCH`).
   * **Single source of truth:** [`engine/lib/zeitenplus/version.rb`](../engine/lib/zeitenplus/version.rb)
     (also returned as `plus_version` by `GET /api/plus/v1/me`).
2. **Upstream Lalabase version (`UPSTREAM_VERSION`):**
   * **Format:** Lalabase Calendar Versioning (`YYYY.M.PATCH`, e.g. `2026.12.1`).
   * **Single source of truth:** [`UPSTREAM_VERSION`](../UPSTREAM_VERSION), mirrored by
     `ARG UPSTREAM_TAG` in [`Dockerfile`](../Dockerfile).

Both axes are paired in every release heading in [`CHANGELOG.md`](../CHANGELOG.md):

```markdown
## [0.17.0] - 2026-12-08 (Lalabase 2026.12.1)
```

## Bump rules

### Pre-1.0 (`0.MINOR.PATCH`)

* **Bump `MINOR` (`0.X.0`)** for new user-facing features, new REST/MCP+ endpoints or tools,
  new `plus_*` database migrations, or breaking API/behaviour changes.
* **Bump `PATCH` (`0.17.X`)** for bug fixes, UI/documentation/CI polish, or **upstream-only
  Lalabase bumps** (`UPSTREAM_VERSION` updated with no new Zeiten+ features).

### `1.0.0+`

Once Zeiten+ reaches `1.0.0`, standard SemVer 2.0.0 applies:

* **Bump `MAJOR`** for breaking changes to REST+, MCP+, migrations, or configuration.
* **Bump `MINOR`** for backward-compatible features and additions.
* **Bump `PATCH`** for bug fixes and upstream-only Lalabase bumps.

## Pull request workflow

Feature and fix pull requests **must not** bump `engine/lib/zeitenplus/version.rb`. Instead,
add user-facing entries under `## [Unreleased]` in the root [`CHANGELOG.md`](../CHANGELOG.md)
(following [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)). Keeping version bumps out
of feature PRs prevents merge conflicts when multiple PRs are open at once.

## Cutting a release

Use [`script/release`](../script/release) to promote `## [Unreleased]`, bump
`engine/lib/zeitenplus/version.rb`, and validate consistency:

1. Prepare the release on an up-to-date `main` branch:
   ```sh
   ./script/release prepare minor           # or patch / major / X.Y.Z
   ./script/release prepare patch --upstream-only   # after merging an upstream-only bump
   ```
   `prepare` verifies `UPSTREAM_VERSION` matches `Dockerfile`, promotes `## [Unreleased]` into a
   new `## [X.Y.Z] - YYYY-MM-DD (Lalabase ...)` heading, updates `version.rb`, and runs
   `./script/release check --tag vX.Y.Z`.
2. Run the full verification gate:
   ```sh
   ./script/gate
   ```
3. Commit, tag, and push:
   ```sh
   git add engine/lib/zeitenplus/version.rb CHANGELOG.md
   git commit -m "chore(release): vX.Y.Z"
   git tag -a vX.Y.Z -m "Zeiten+ vX.Y.Z (Lalabase YYYY.M.P)"
   git push origin main vX.Y.Z
   ```

## Automated GitHub Releases and private GHCR tags

* Pushing any `v*` tag triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml),
  which validates `./script/release check --tag` and creates (or updates) the GitHub Release
  with notes extracted by `./script/release notes`.
* [`.github/workflows/ci.yml`](../.github/workflows/ci.yml) also runs on `v*` tags and publishes
  private multi-arch container images to `ghcr.io/bejonwe/zeitenplus` tagged with
  `:<version>-<upstream>`, `:<version>`, and `:<upstream>-<short_sha>` (and `:<upstream>-<short_sha>`,
  `:<upstream>`, `:latest` on `main`), guarded by `script/ghcr_private_check`.
