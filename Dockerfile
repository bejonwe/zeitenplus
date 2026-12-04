# syntax=docker/dockerfile:1
# check=error=true

ARG LALABASE_TAG=2026.12.1
FROM ghcr.io/lalabase/lalabase:${LALABASE_TAG}

USER root

COPY --chown=1000:1000 engine/ /rails/plus/engine/
COPY --chown=1000:1000 overlay/config/initializers/lalabase_plus.rb /rails/config/initializers/lalabase_plus.rb
COPY --chown=1000:1000 overlay/lib/tasks/lalabase_plus.rake /rails/lib/tasks/lalabase_plus.rake

# Recompile assets so the engine's Stimulus modules (controllers/plus/*) are
# included in the Sprockets manifest and importmap digest map.
RUN SECRET_KEY_BASE_DUMMY=1 ASSET_HOST= LALABASE_HOST=localhost ./bin/rails assets:precompile && \
    rm -f tmp/local_secret.txt && \
    chown -R 1000:1000 /rails/public/assets /rails/config/manifest.json /rails/tmp /rails/log /rails/storage

USER 1000:1000
