# Build gosu with a current Go toolchain; Alpine's `go` package lags behind
# and carries Go stdlib CVEs, so build it here instead of via apk's go.
FROM golang:1.27.5-alpine@sha256:373193bcdbf03ded14f4fce730caddd5fd877bebf719d7829c50a75589e45c8d AS gosu-builder
RUN CGO_ENABLED=0 GOBIN=/usr/local/bin go install -ldflags="-s -w" github.com/tianon/gosu@1.20

FROM postgres:18-alpine@sha256:4239b4eefbca93fc6c8acc998198c6fdccfdf74d1c05f4aebf882998bdc01411

# Security update - CACHE_BUST is set by CI to force a fresh apk upgrade
ARG CACHE_BUST
# Update base packages to fix CVEs (e.g., zlib)
RUN apk upgrade --no-cache

# Install gettext for envsubst (required by init scripts that use environment variables)
RUN apk add --no-cache gettext

# Replace gosu with the version built on current Go (fixes Go stdlib CVEs)
COPY --from=gosu-builder /usr/local/bin/gosu /usr/local/bin/gosu
RUN gosu --version

# Install PostgreSQL extensions (pg_partman and pg_cron)
RUN apk add --no-cache --virtual .build-deps \
        git \
        build-base \
        postgresql-dev \
        clang22 \
        llvm22 \
    && cd /tmp \
    # Install pg_partman v5.5.1
    && git clone --branch v5.5.1 --depth 1 https://github.com/pgpartman/pg_partman.git \
    && cd pg_partman \
    && make \
    && make install \
    && cd /tmp \
    # Install pg_cron v1.6.8 for scheduled jobs
    && git clone --branch v1.6.8 --depth 1 https://github.com/citusdata/pg_cron.git \
    && cd pg_cron \
    && make \
    && make install \
    && cd / \
    && rm -rf /tmp/pg_partman /tmp/pg_cron \
    && apk del .build-deps

# Configure PostgreSQL to preload pg_cron
RUN echo "shared_preload_libraries = 'pg_cron'" >> /usr/local/share/postgresql/postgresql.conf.sample

# Copy extension initialization script
# Prefixed with 00- to ensure it runs before other init scripts (like 01-init-users.sh)
COPY 00-init-extensions.sql /docker-entrypoint-initdb.d/

USER postgres
