#!/bin/sh
# Verify a finished runtime image, as the last build step, so a broken image
# fails the build instead of the deploy. Portable POSIX sh (dash / busybox).
#
#   verify-runtime.sh <variant>      variant: cli | zts | fpm | apache
#
# Every variant runs the full tests/smoke.php in the CLI: unlike a
# class_exists() check this actually starts V8, so it also catches a missing
# or mismatched V8 library in the runtime image (ld.so.conf, RPATH, libnode).
# The server variants additionally check their own SAPI:
#   fpm     php-fpm's config is valid and the fpm binary loads v8js
#   apache  Apache starts and mod_php runs V8Js for a real HTTP request
#
# Expects tests/smoke.php mounted at /tests/smoke.php.

set -eu

variant="${1:?usage: verify-runtime.sh <cli|zts|fpm|apache>}"

php /tests/smoke.php

case "$variant" in
    cli|zts)
        ;;
    fpm)
        php-fpm -t
        if ! php-fpm -m | grep -qx v8js; then
            echo "FAIL: php-fpm does not load v8js" >&2
            exit 1
        fi
        echo "fpm OK: php-fpm loads v8js"
        ;;
    apache)
        # BuildKit RUN steps can share the host's network, so the parallel
        # apache builds (one per PHP version) must not all bind :80. Run
        # Apache from a throwaway copy of its config, listening on a free
        # loopback port picked by the kernel.
        port="$(php -r '$s = stream_socket_server("tcp://127.0.0.1:0"); $n = stream_socket_get_name($s, false); echo substr($n, strrpos($n, ":") + 1);')"
        conf="$(mktemp -d)/apache2"
        cp -a /etc/apache2 "$conf"
        printf 'Listen 127.0.0.1:%s\n' "$port" > "$conf/ports.conf"
        sed -i "s/<VirtualHost \*:80>/<VirtualHost *:${port}>/" "$conf"/sites-enabled/*.conf

        probe=/var/www/html/__v8js_probe.php
        printf '%s\n' '<?php echo (new V8Js())->executeString("6 * 7");' > "$probe"
        APACHE_CONFDIR="$conf" apache2ctl start
        out=""
        i=0
        while [ "$i" -lt 20 ]; do
            out="$(PORT="$port" php -r 'echo @file_get_contents("http://127.0.0.1:" . getenv("PORT") . "/__v8js_probe.php");' || true)"
            [ "$out" = "42" ] && break
            i=$((i + 1))
            sleep 0.5
        done
        # `apache2ctl stop` only signals Apache; wait (up to 10 s) for it to
        # exit, which it marks by removing its pid file.
        pidfile="$(. "$conf/envvars" && echo "$APACHE_PID_FILE")"
        APACHE_CONFDIR="$conf" apache2ctl stop || true
        i=0
        while [ -e "$pidfile" ] && [ "$i" -lt 20 ]; do
            i=$((i + 1))
            sleep 0.5
        done
        rm -f "$probe"
        rm -rf "$(dirname "$conf")"
        if [ "$out" != "42" ]; then
            echo "FAIL: Apache/mod_php did not run V8Js (got: '$out')" >&2
            exit 1
        fi
        echo "apache OK: mod_php ran V8Js over HTTP"
        ;;
    *)
        echo "unknown variant '$variant'" >&2
        exit 1
        ;;
esac

composer --version > /dev/null
