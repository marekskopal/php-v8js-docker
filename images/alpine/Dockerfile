# syntax=docker/dockerfile:1.7
#
# Alpine image: links v8js against the V8 bundled in Alpine's `nodejs-dev`
# package. This intentionally diverges from the Debian build (which uses
# depot_tools). Rationale:
#
#   * V8's build system assumes glibc + Chromium's bundled clang sysroot;
#     building it on musl/Alpine via depot_tools is not supported upstream
#     (phpv8/v8js's own CI takes this same shortcut — see their build-test.yml
#     `alpine` job).
#   * The Alpine release is pinned via OS_TAG (php:<v>-<variant>-alpine3.24),
#     whose nodejs package ships V8 13.6 (Node 24) — the same major as the
#     Debian image's pinned V8. The exact V8 version is whatever nodejs-dev
#     provides at build time; /etc/v8.version records it.

ARG PHP_VERSION=8.4
ARG PHP_VARIANT=cli
# Version pins have no default here: docker-bake.hcl is their single source
# (ALPINE_VERSION → OS_TAG, V8JS_REF), so build with `docker buildx bake`.
# Without them a plain `docker build` fails fast: an empty OS_TAG asks for
# a `php:<v>-cli-` base that does not exist, an empty V8JS_REF stops
# install-v8js.sh. The Alpine release is pinned because 3.25's nodejs is
# Node 26 / V8 14.x, which v8js doesn't build against yet.
ARG OS_TAG
ARG V8JS_REF
# Threading model of the PHP base used to COMPILE v8js. A `.so` built on an
# NTS base cannot load into a ZTS PHP (and vice versa) — the TSRM ABI differs.
# Keep this in lock-step with the runtime: `cli` for the NTS variants
# (cli/fpm), `zts` for the thread-safe variant. The bake file sets it.
# From PHP 8.6 on every official base is thread-safe and there is no `zts`
# tag, so `cli` is the only builder there.
ARG BUILDER_VARIANT=cli

# ---------------------------------------------------------------------------
# Stage 1: v8js extension builder.
# ---------------------------------------------------------------------------
FROM php:${PHP_VERSION}-${BUILDER_VARIANT}-${OS_TAG} AS ext-builder

ARG V8JS_REF

RUN apk add --no-cache --virtual .build-deps \
        autoconf \
        build-base \
        git \
        nodejs-dev \
        pkgconfig

COPY scripts/install-v8js.sh /usr/local/bin/install-v8js.sh
COPY patches/ /usr/local/share/v8js-patches/
COPY tests/smoke.php /tmp/smoke.php

# Node.js's V8 is built WITHOUT pointer compression / sandbox — passing those
# defines would crash `new V8Js()` with "Embedder-vs-V8 build configuration
# mismatch". Leave V8JS_CPPFLAGS empty so we inherit Node's V8 config.
# V8_PREFIX is empty so configure auto-detects via system include/lib paths
# populated by nodejs-dev (which puts headers under /usr/include/node/).
RUN chmod +x /usr/local/bin/install-v8js.sh && \
    V8JS_REF=${V8JS_REF} V8_PREFIX= \
        /usr/local/bin/install-v8js.sh && \
    php /tmp/smoke.php && \
    php -r 'echo V8Js::V8_VERSION;' > /tmp/v8.version

# ---------------------------------------------------------------------------
# Stage 2: runtime. PHP_VARIANT chooses cli or fpm (no apache-alpine in the
# official PHP image set).
# ---------------------------------------------------------------------------
FROM php:${PHP_VERSION}-${PHP_VARIANT}-${OS_TAG} AS runtime

ARG PHP_VERSION
ARG PHP_VARIANT
ARG V8JS_REF
# Re-declared so the LABELs below see it (a pre-FROM ARG is only in scope for FROM).
ARG OS_TAG

# v8js.so links against libnode (which embeds V8); the `nodejs-libs`
# subpackage provides libnode.so.X without the `node` CLI binary, keeping
# the runtime image smaller. `nodejs-dev` (build stage) pulled this in
# transitively; we install it explicitly here.
RUN apk add --no-cache nodejs-libs

COPY --from=ext-builder /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=ext-builder /usr/local/etc/php/conf.d/v8js.ini /usr/local/etc/php/conf.d/v8js.ini
COPY --from=ext-builder /tmp/v8.version /etc/v8.version

COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer

# Verify the finished image: full smoke test (starts V8, so it catches RPATH /
# ld.so.conf / libnode regressions) plus a check of the variant's own SAPI
# (php-fpm, Apache mod_php). Bind mounts keep the test files out of the image.
RUN --mount=type=bind,source=tests/smoke.php,target=/tests/smoke.php \
    --mount=type=bind,source=scripts/verify-runtime.sh,target=/usr/local/bin/verify-runtime.sh \
    sh /usr/local/bin/verify-runtime.sh "${PHP_VARIANT}"

LABEL org.opencontainers.image.title="php-v8js" \
      org.opencontainers.image.description="PHP ${PHP_VERSION} (${PHP_VARIANT}) on Alpine with the v8js extension (linked against Alpine's nodejs V8) and Composer 2." \
      org.opencontainers.image.source="https://github.com/marekskopal/php-v8js-docker" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="marekskopal" \
      org.opencontainers.image.base.name="docker.io/library/php:${PHP_VERSION}-${PHP_VARIANT}-${OS_TAG}" \
      php.version="${PHP_VERSION}" \
      php.variant="${PHP_VARIANT}" \
      v8.source="alpine-nodejs" \
      v8js.ref="${V8JS_REF}"
