# syntax=docker/dockerfile:1.7
#
# Debian (trixie / Debian 13) image: builds V8 from source via depot_tools,
# then the v8js PHP extension, then assembles a slim runtime on the official
# PHP base.

ARG PHP_VERSION=8.4
ARG PHP_VARIANT=cli
ARG OS_TAG=trixie
# Threading model of the PHP base used to COMPILE v8js. A `.so` built on an
# NTS base cannot load into a ZTS PHP (and vice versa) — the TSRM ABI differs.
# Keep this in lock-step with the runtime: `cli` for the NTS variants
# (cli/fpm/apache), `zts` for the thread-safe variant. The bake file sets it.
ARG BUILDER_VARIANT=cli
# Version pins have no default here: docker-bake.hcl is their single source
# (V8_VERSION, V8JS_REF), so build with `docker buildx bake`. A plain
# `docker build` without --build-arg fails fast in build-v8.sh /
# install-v8js.sh ("V8_VERSION is required" / "V8JS_REF is required").
ARG V8_VERSION
ARG V8JS_REF
ARG V8_PREFIX=/opt/v8

# ---------------------------------------------------------------------------
# Stage 1: V8 builder. Intentionally based on debian:trixie-slim (not the
# PHP image) so the cache layer is shared between all PHP versions.
# ---------------------------------------------------------------------------
FROM debian:${OS_TAG}-slim AS v8-builder

ARG V8_VERSION
ARG V8_PREFIX
ARG TARGETARCH

# clang / lld / llvm / libclang-rt-dev: V8 13.4+ needs Clang (its arm64 NEON
# code relies on Clang's lax vector typing), and Chromium ships no Linux arm64
# clang bundle, so we use Debian's. The unversioned metapackages track
# whatever LLVM trixie defaults to — build-v8.sh detects the version at build
# time. build-essential stays for libstdc++ headers and the V8_TOOLCHAIN=gcc
# fallback.
RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
        build-essential \
        ca-certificates \
        clang \
        curl \
        git \
        libclang-rt-dev \
        libglib2.0-dev \
        lld \
        llvm \
        patchelf \
        pkg-config \
        python3 \
        xz-utils && \
    rm -rf /var/lib/apt/lists/*

COPY scripts/build-v8.sh /usr/local/bin/build-v8.sh
RUN chmod +x /usr/local/bin/build-v8.sh && \
    V8_VERSION=${V8_VERSION} V8_PREFIX=${V8_PREFIX} TARGETARCH=${TARGETARCH} \
        /usr/local/bin/build-v8.sh

# ---------------------------------------------------------------------------
# Stage 2: v8js extension builder. BUILDER_VARIANT selects the threading model
# of the PHP base: `cli` (NTS) yields a .so ABI-compatible with cli/fpm/apache
# (they share headers within a PHP minor); `zts` yields the thread-safe build.
# From PHP 8.6 on every official base is thread-safe and there is no `zts` tag,
# so `cli` is the only builder there.
# ---------------------------------------------------------------------------
FROM php:${PHP_VERSION}-${BUILDER_VARIANT}-${OS_TAG} AS ext-builder

ARG V8JS_REF
ARG V8_PREFIX

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
        build-essential \
        ca-certificates \
        git \
        libglib2.0-0 \
        pkg-config && \
    rm -rf /var/lib/apt/lists/*

COPY --from=v8-builder ${V8_PREFIX} ${V8_PREFIX}
COPY scripts/install-v8js.sh /usr/local/bin/install-v8js.sh
COPY patches/ /usr/local/share/v8js-patches/
COPY tests/smoke.php /tmp/smoke.php
# build-v8.sh enables pointer compression + sandbox in V8's args.gn; the
# extension MUST be compiled with the matching defines or `new V8Js()` aborts.
RUN chmod +x /usr/local/bin/install-v8js.sh && \
    V8JS_REF=${V8JS_REF} \
    V8_PREFIX=${V8_PREFIX} \
    V8JS_CPPFLAGS="-DV8_COMPRESS_POINTERS -DV8_ENABLE_SANDBOX" \
        /usr/local/bin/install-v8js.sh && \
    php /tmp/smoke.php

# ---------------------------------------------------------------------------
# Stage 3: runtime. PHP_VARIANT chooses cli / fpm / apache (Debian-only).
# ---------------------------------------------------------------------------
FROM php:${PHP_VERSION}-${PHP_VARIANT}-${OS_TAG} AS runtime

ARG V8_PREFIX
ARG V8_VERSION
ARG V8JS_REF
ARG PHP_VERSION
ARG PHP_VARIANT
# Re-declared so the LABELs below see it (a pre-FROM ARG is only in scope for FROM).
ARG OS_TAG

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install --no-install-recommends -y \
        libglib2.0-0 && \
    rm -rf /var/lib/apt/lists/*

COPY --from=v8-builder ${V8_PREFIX}/lib ${V8_PREFIX}/lib
RUN echo "${V8_PREFIX}/lib" > /etc/ld.so.conf.d/v8.conf && ldconfig

COPY --from=ext-builder /usr/local/lib/php/extensions/ /usr/local/lib/php/extensions/
COPY --from=ext-builder /usr/local/etc/php/conf.d/v8js.ini /usr/local/etc/php/conf.d/v8js.ini

COPY --from=composer:2 /usr/bin/composer /usr/local/bin/composer

# Verify the finished image: full smoke test (starts V8, so it catches RPATH /
# ld.so.conf / libnode regressions) plus a check of the variant's own SAPI
# (php-fpm, Apache mod_php). Bind mounts keep the test files out of the image.
RUN --mount=type=bind,source=tests/smoke.php,target=/tests/smoke.php \
    --mount=type=bind,source=scripts/verify-runtime.sh,target=/usr/local/bin/verify-runtime.sh \
    sh /usr/local/bin/verify-runtime.sh "${PHP_VARIANT}"

LABEL org.opencontainers.image.title="php-v8js" \
      org.opencontainers.image.description="PHP ${PHP_VERSION} (${PHP_VARIANT}) on Debian ${OS_TAG} with the v8js extension and Composer 2." \
      org.opencontainers.image.source="https://github.com/marekskopal/php-v8js-docker" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="marekskopal" \
      org.opencontainers.image.base.name="docker.io/library/php:${PHP_VERSION}-${PHP_VARIANT}-${OS_TAG}" \
      php.version="${PHP_VERSION}" \
      php.variant="${PHP_VARIANT}" \
      v8.version="${V8_VERSION}" \
      v8js.ref="${V8JS_REF}"
