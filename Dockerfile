# syntax=docker/dockerfile:1
# check=error=true

ARG BUILDPLATFORM
ARG UPSTREAM_TAG=2026.12.1

FROM --platform=$BUILDPLATFORM ghcr.io/lalabase/lalabase:${UPSTREAM_TAG} AS assets

USER root

COPY --chown=1000:1000 engine/ /rails/plus/engine/
COPY --chown=1000:1000 overlay/config/initializers/zeitenplus.rb /rails/config/initializers/zeitenplus.rb
COPY --chown=1000:1000 overlay/lib/tasks/zeitenplus.rake /rails/lib/tasks/zeitenplus.rake

# Recompile assets natively on the build host so multi-arch builds skip QEMU Ruby emulation.
RUN SECRET_KEY_BASE_DUMMY=1 ASSET_HOST= LALABASE_HOST=localhost ./bin/rails assets:precompile && \
    rm -f tmp/local_secret.txt

FROM ghcr.io/lalabase/lalabase:${UPSTREAM_TAG}

COPY --chown=1000:1000 engine/ /rails/plus/engine/
COPY --chown=1000:1000 overlay/config/initializers/zeitenplus.rb /rails/config/initializers/zeitenplus.rb
COPY --chown=1000:1000 overlay/lib/tasks/zeitenplus.rake /rails/lib/tasks/zeitenplus.rake
COPY --from=assets --chown=1000:1000 /rails/public/assets/ /rails/public/assets/
COPY --from=assets --chown=1000:1000 /rails/config/manifest.json /rails/config/manifest.json

USER 1000:1000
