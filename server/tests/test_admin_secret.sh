#!/usr/bin/env bash
# Tests for server/admin-secret.sh. Linux or Git Bash.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d)"
trap 'rm -rf -- "${W:?}"' EXIT
P=0 F=0
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then echo "ok    $d"; P=$((P + 1)); else echo "FAIL  $d"; F=$((F + 1)); fi; }
not() { ! "$@"; }
run() { PORTFOLIO_DIR="$W" SECRET_SKIP_ROOT=1 bash "$HERE/../admin-secret.sh" >"$W/out" 2>&1; }
key() { sed -n 's/^ADMIN_SECRET_KEY=//p' "$W/.env"; }
t "without a .env it stops"                    not run
printf 'SITE_URL=https://example.test\nAPP_DB_PASSWORD=abc\n# ADMIN_SECRET_KEY=CHANGE-ME\n' >"$W/.env"
t "adds a key"                                 run
t "64 hex characters"                          bash -c '[[ "$1" =~ ^[0-9a-f]{64}$ ]]' _ "$(key)"
t "the key is never printed"                   not grep -qF "$(key)" "$W/out"
t "other settings are kept"                    grep -qx APP_DB_PASSWORD=abc "$W/.env"
first="$(key)"
t "a second run succeeds"                      run
t "and keeps the key"                          test "$(key)" = "$first"
printf 'ADMIN_SECRET_KEY=\n' >"$W/.env"
t "an empty setting is filled"                 run
t "exactly one key line"                       test "$(grep -c '^ADMIN_SECRET_KEY=' "$W/.env")" = 1
printf 'ADMIN_SECRET_KEY=short\n' >"$W/.env"
t "a short key is refused, not replaced"       not run
t "it is still there"                          grep -qx ADMIN_SECRET_KEY=short "$W/.env"
echo
echo "$P passed, $F failed"
[ "$F" = 0 ]
