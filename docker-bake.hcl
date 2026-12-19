# docker buildx bake matrix for the php-v8js image set.
#
# Convention for tags mirrors the official `php` image:
#   <php>-<variant>-<os>     e.g. 8.4-fpm-trixie   (always available)
#   <php>-<variant>          e.g. 8.4-fpm           (Debian shorthand, like upstream php image)
#   <php>                    e.g. 8.4               (cli, Debian — latest within the minor)
#   latest                   = newest PHP + cli + Debian
#
# Usage:
#   docker buildx bake                  # build everything for the default platforms
#   docker buildx bake debian-cli       # one target group
#   docker buildx bake --push           # push tagged images to the registry

variable "REGISTRY" { default = "docker.io" }
variable "REPO"     { default = "marekskopal/php-v8js" }
# Version pins: V8_VERSION, V8JS_REF and ALPINE_VERSION are set here and
# nowhere else (the Dockerfiles declare them without defaults), so a bump is a
# one-line change. Override any of them for one build with an environment
# variable of the same name, e.g. `ALPINE_VERSION=3.25 docker buildx bake`.
# Renovate (.github/renovate.json5) proposes bumps through the
# `# renovate:` lines; its holds (V8 < 14, Alpine < 3.25) live there too.
#
# V8_VERSION must be a four-part release tag (e.g. 13.9.205.21): V8 removed
# its plain X.Y.Z tags for 13.x, see README "Why 13.9.205.21 on Debian".
# renovate: datasource=git-tags depName=v8 packageName=https://chromium.googlesource.com/v8/v8.git
variable "V8_VERSION" { default = "13.9.205.21" }

# Pinned to phpv8/v8js php8 @ 8a39efa3 (PR #545 merge: PHP 8.4 + memory-leak
# fixes). Bump deliberately, not "latest", so images are reproducible. Must be
# the full 40-char SHA: install-v8js.sh fetches it directly by commit.
# renovate: datasource=git-refs depName=v8js packageName=https://github.com/phpv8/v8js currentValue=php8
variable "V8JS_REF" { default = "8a39efa3cf3b275e402ddf3c4f6b611a5f69a499" }

# Alpine release of the upstream php base. Pinned rather than following the
# floating `-alpine` tag because the Alpine image links v8js against
# Alpine's nodejs-dev: 3.25 ships Node 26 (V8 14.x), which v8js can't build
# against yet (phpv8/v8js#546), while 3.24 has Node 24 (V8 13.6). Bump once
# V8 14 support lands upstream. Published tags stay `<php>-<variant>-alpine`.
# renovate: datasource=docker depName=alpine
variable "ALPINE_VERSION" { default = "3.24" }

variable "PLATFORMS" {
  default = ["linux/amd64", "linux/arm64"]
}

# Which PHP minor is considered "current" — gets the bare :latest and :<php>
# convenience tags. Bump this when a new PHP minor is added.
variable "LATEST_PHP" { default = "8.6" }

variable "PHP_VERSIONS" {
  default = ["8.4", "8.5", "8.6"]
}

# PHP minors that still have a separate upstream `php:<v>-zts-*` base. From
# 8.6 on every official php image is thread-safe (cli/fpm/apache included)
# and the `zts` tags are gone, so 8.6+ must NOT be added here — use the
# regular variants instead.
variable "PHP_ZTS_VERSIONS" {
  default = ["8.4", "8.5"]
}

function "img" {
  params = [tag]
  result = "${REGISTRY}/${REPO}:${tag}"
}

# Extra tags applied to the Debian-trixie-cli image of LATEST_PHP only.
function "extra_latest_tags" {
  params = [php, variant, os]
  result = (php == LATEST_PHP && variant == "cli" && os == "trixie") ? [img("latest")] : []
}

# Debian "shorthand" tag (e.g. :8.4-cli) only for the trixie row, since
# trixie is the default for the upstream php image. cli also gets bare :<php>.
function "debian_shorthand_tags" {
  params = [php, variant, os]
  result = (os != "trixie") ? [] : (variant == "cli" ? [img("${php}-${variant}"), img(php)] : [img("${php}-${variant}")])
}

group "default" {
  targets = ["debian", "alpine"]
}

group "debian" {
  targets = ["debian-cli", "debian-fpm", "debian-apache", "debian-zts"]
}

group "alpine" {
  targets = ["alpine-cli", "alpine-fpm", "alpine-zts"]
}

target "_common" {
  context    = "."
  platforms  = PLATFORMS
  pull       = true
  # No cache-from/cache-to here: the `gha` backend only works inside GitHub
  # Actions (it needs the runner's cache token), so local builds use the
  # builder's own cache. CI sets a per-arch gha cache in release.yml.
}

target "_debian" {
  inherits   = ["_common"]
  dockerfile = "images/debian/Dockerfile"
  args = {
    OS_TAG     = "trixie"
    V8_VERSION = V8_VERSION
    V8JS_REF   = V8JS_REF
  }
}

target "_alpine" {
  inherits   = ["_common"]
  dockerfile = "images/alpine/Dockerfile"
  args = {
    OS_TAG   = "alpine${ALPINE_VERSION}"
    V8JS_REF = V8JS_REF
  }
}

target "debian-cli" {
  inherits = ["_debian"]
  name     = "debian-cli-${replace(php, ".", "")}"
  matrix   = { php = PHP_VERSIONS }
  args = {
    PHP_VERSION = php
    PHP_VARIANT = "cli"
  }
  tags = concat(
    [img("${php}-cli-trixie")],
    debian_shorthand_tags(php, "cli", "trixie"),
    extra_latest_tags(php, "cli", "trixie"),
  )
}

target "debian-fpm" {
  inherits = ["_debian"]
  name     = "debian-fpm-${replace(php, ".", "")}"
  matrix   = { php = PHP_VERSIONS }
  args = {
    PHP_VERSION = php
    PHP_VARIANT = "fpm"
  }
  tags = concat(
    [img("${php}-fpm-trixie")],
    debian_shorthand_tags(php, "fpm", "trixie"),
  )
}

target "debian-apache" {
  inherits = ["_debian"]
  name     = "debian-apache-${replace(php, ".", "")}"
  matrix   = { php = PHP_VERSIONS }
  args = {
    PHP_VERSION = php
    PHP_VARIANT = "apache"
  }
  tags = concat(
    [img("${php}-apache-trixie")],
    debian_shorthand_tags(php, "apache", "trixie"),
  )
}

# Thread-safe (ZTS) build. The ext-builder compiles v8js on the matching `zts`
# PHP base via BUILDER_VARIANT so the .so loads into a ZTS runtime (e.g.
# FrankenPHP, which embeds a ZTS PHP). cli/fpm/apache stay NTS (up to 8.5).
target "debian-zts" {
  inherits = ["_debian"]
  name     = "debian-zts-${replace(php, ".", "")}"
  matrix   = { php = PHP_ZTS_VERSIONS }
  args = {
    PHP_VERSION     = php
    PHP_VARIANT     = "zts"
    BUILDER_VARIANT = "zts"
  }
  tags = concat(
    [img("${php}-zts-trixie")],
    debian_shorthand_tags(php, "zts", "trixie"),
  )
}

target "alpine-cli" {
  inherits = ["_alpine"]
  name     = "alpine-cli-${replace(php, ".", "")}"
  matrix   = { php = PHP_VERSIONS }
  args = {
    PHP_VERSION = php
    PHP_VARIANT = "cli"
  }
  tags = [img("${php}-cli-alpine")]
}

target "alpine-fpm" {
  inherits = ["_alpine"]
  name     = "alpine-fpm-${replace(php, ".", "")}"
  matrix   = { php = PHP_VERSIONS }
  args = {
    PHP_VERSION = php
    PHP_VARIANT = "fpm"
  }
  tags = [img("${php}-fpm-alpine")]
}

# Thread-safe (ZTS) build — see debian-zts. Compiles v8js against the `zts`
# Alpine PHP base so the .so can be copied into a musl ZTS runtime such as the
# FrankenPHP Alpine image.
target "alpine-zts" {
  inherits = ["_alpine"]
  name     = "alpine-zts-${replace(php, ".", "")}"
  matrix   = { php = PHP_ZTS_VERSIONS }
  args = {
    PHP_VERSION     = php
    PHP_VARIANT     = "zts"
    BUILDER_VARIANT = "zts"
  }
  tags = [img("${php}-zts-alpine")]
}
