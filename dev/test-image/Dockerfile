# Test image for lalabaseplus: Ruby 4.0.10 with upstream's gems from ./upstream,
# PostgreSQL client tools, libvips, ImageMagick and Chromium for system specs.
#
#   script/upstream
#   docker compose -f dev/docker-compose.test.yml build
#   docker compose -f dev/docker-compose.test.yml run --rm test bundle exec rspec plus/engine/spec
ARG RUBY_VERSION=4.0.10
FROM docker.io/library/ruby:${RUBY_VERSION}-slim-trixie

ENV RAILS_ENV=test \
    BUNDLE_PATH=/usr/local/bundle \
    LALABASE_CONTAINER=1

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential git libpq-dev libyaml-dev pkg-config \
      libvips42t64 libvips-dev imagemagick poppler-utils \
      postgresql-client chromium chromium-driver \
      nodejs npm curl ca-certificates && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

WORKDIR /workspace/upstream

COPY upstream/Gemfile upstream/Gemfile.lock ./
# gcc 14 on trixie turns stringio's pointer-type warning into an error.
RUN gem install --no-document \
      --install-dir "${BUNDLE_PATH}/ruby/$(ruby -e 'print RbConfig::CONFIG["ruby_version"]')" \
      stringio -v "$(sed -n 's/^    stringio (\(.*\))$/\1/p' Gemfile.lock)" -- \
      --with-cflags="$(ruby -e 'print RbConfig::CONFIG["CFLAGS"]') -fpermissive" && \
    bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

CMD ["sleep", "infinity"]
