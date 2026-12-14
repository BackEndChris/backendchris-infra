#!/usr/bin/env bash
# Tests for server/go-public.sh with docker, dig, curl and git stubbed. Linux or Git Bash.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$HERE/../.."
W="$(mktemp -d)"
trap 'rm -rf -- "${W:?}"' EXIT
P=0 F=0
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then echo "ok    $d"; P=$((P + 1)); else echo "FAIL  $d"; F=$((F + 1)); sed 's/^/        /' "$W/out"; fi; }
SHA="$(printf '1%.0s' {1..40})"
mkdir -p "$W/stubs"
stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$W/stubs/$1"; chmod +x "$W/stubs/$1"; }
stub git 'case "$*" in *rev-parse*) echo "$T_HEAD" ;; *status*) printf "%s" "$T_DIRTY" ;; esac'
stub dig 'case "$2" in A) echo "$T_A" ;; AAAA) printf "%s" "$T_AAAA" ;; esac'
stub sleep ':'
stub docker '
echo "$*" >>"$T_LOG"
case "$*" in
  "exec portfolio-app python -c"*admin/login*) exit "$T_LOGIN" ;;
  "exec portfolio-app python -c"*) exit "$T_READY" ;;
  "exec portfolio-app python -m app.release") exit "$T_RELEASE" ;;
  "compose config --images") echo caddy:test ;;
  "compose ps -q caddy") echo cid ;;
  inspect*) echo "$T_HEALTH" ;;
  run*) exit "$T_VALIDATE" ;;
esac'
stub curl '
url="${@: -1}"
[ "$T_CERT" = 0 ] || exit 60
case "$*" in
  *http_code*admin*|*admin*http_code*) echo "$T_ADMIN_CODE"; exit 0 ;;
  *http_code*) echo "$T_CODE"; exit 0 ;;
esac
case "$url" in */) echo "$T_FRONT" ;; esac'

env_start='DOMAIN=example.test
ACME_EMAIL=a@example.test
SITE_MODE=private
OWNER_IP=192.0.2.7'
reset() {
  export T_HEAD="$SHA" T_DIRTY="" T_A=203.0.113.9 T_AAAA="" T_READY=0 T_RELEASE=0 T_VALIDATE=0 T_HEALTH=healthy T_CERT=0 T_CODE=200 T_LOGIN=0 T_ADMIN_CODE=404
  export T_FRONT="<p>Nothing to see here yet.</p>" T_LOG="$W/docker.log" T_VERIFY=0
  : >"$T_LOG"
  I="$W/infra"; rm -rf "$I" "$W/legal" "$W/spool"; mkdir -p "$I/server" "$I/caddy" "$W/legal/public" "$W/legal/private-test" "$W/spool"
  cp "$ROOT/server/go-public.sh" "$ROOT/server/render-legal.sh" "$I/server/"; cp -r "$ROOT/legal" "$I/legal"
  printf '#!/usr/bin/env bash\nexit "$T_VERIFY"\n' >"$I/server/verify.sh"
  printf '%s\n' "$env_start" >"$I/caddy/.env"
  printf '%s=Value\n' NAME STREET POSTCODE_CITY COUNTRY EMAIL MAIL_PROVIDER AUTHORITY_NAME AUTHORITY_ADDRESS >"$W/legal/identity.env"
  echo old-page >"$W/legal/public/datenschutz.html"
  echo result=ok >"$W/spool/status"
}
go() { PATH="$W/stubs:$PATH" INFRA_DIR="$I" LEGAL_BASE="$W/legal" BACKUP_SPOOL="$W/spool" GO_SKIP_ROOT=1 GO_SERVER_IP=203.0.113.9 GO_WAIT=2 \
  bash "$I/server/go-public.sh" --commit "$SHA" "$@" >"$W/out" 2>&1; }
env_has() { grep -qx "$1" "$I/caddy/.env"; }
untouched() { [ "$(cat "$I/caddy/.env")" = "$env_start" ] && [ "$(cat "$W/legal/public/datenschutz.html")" = old-page ] && ! grep -q 'compose up' "$T_LOG"; }
restored() { [ "$(cat "$I/caddy/.env")" = "$env_start" ] && [ "$(cat "$W/legal/public/datenschutz.html")" = old-page ] &&
  [ "$(grep -c 'compose up' "$T_LOG")" = 2 ] && grep -q '^Restored' "$W/out"; }
no_leftovers() { [ -z "$(ls -d "$I"/caddy/.env.go.* 2>/dev/null)" ]; }

reset; t "placeholder stage succeeds"            go --stage placeholder
t "it is public with the placeholder"            bash -c "grep -qx SITE_MODE=public '$I/caddy/.env' && grep -qx FRONT=placeholder '$I/caddy/.env'"
t "no owner address is left behind"              bash -c "! grep -q OWNER_IP '$I/caddy/.env'"
t "the app is not opened"                        bash -c "! grep -q PUBLIC_APP '$I/caddy/.env'"
t "the placeholder notice is rendered"           grep -q 'content="placeholder"' "$W/legal/public/datenschutz.html"
t "other settings are kept"                      env_has ACME_EMAIL=a@example.test
t "no work folder is left"                       no_leftovers
t "publication is recorded"                      test -e "$W/legal/published"
reset; t "preview succeeds"                      go --stage preview --owner-ip 192.0.2.7
t "only the owner is named for the app"          bash -c "grep -qx FRONT=preview '$I/caddy/.env' && grep -qx OWNER_IP=192.0.2.7 '$I/caddy/.env' && ! grep -q PUBLIC_APP '$I/caddy/.env'"
reset; T_FRONT="<h1>Portfolio</h1>"; export T_ADMIN_CODE=404; t "launch succeeds" go --stage launch --owner-ip 192.0.2.7
t "/admin stays with the owner"                  bash -c "grep -qx ADMIN_ACCESS=owner '$I/caddy/.env' && grep -qx OWNER_IP=192.0.2.7 '$I/caddy/.env'"
reset; T_FRONT="<h1>Portfolio</h1>"; t "launch with an open admin login succeeds" go --stage launch --admin-public
t "and says so in the settings"                  bash -c "grep -qx ADMIN_ACCESS=public '$I/caddy/.env' && ! grep -q OWNER_IP '$I/caddy/.env'"
reset; T_FRONT="<h1>Portfolio</h1>"; go --stage launch --admin-public
t "launch opens the app"                         bash -c "grep -qx FRONT=portfolio '$I/caddy/.env' && grep -qx PUBLIC_APP=yes '$I/caddy/.env'"
t "launch renders the app notice"                grep -q 'content="app"' "$W/legal/public/datenschutz.html"
t "launch ran the release check"                 grep -q 'python -m app.release' "$T_LOG"
reset; t "private goes back"                     go --stage private --owner-ip 192.0.2.7
t "and is private again"                         env_has SITE_MODE=private

# Refused before anything changes.
no() { local d="$1" why="$2"; shift 2; t "$d: refused" not go "$@"; t "$d: says why" grep -q "STOP: .*$why" "$W/out"; t "$d: nothing changed" untouched; }
not() { ! "$@"; }
reset; no "unknown stage" "--stage" --stage public
reset; no "preview without an address" "--owner-ip" --stage preview
reset; no "launch without an admin choice" "--admin-public" --stage launch
reset; no "both admin choices" "not both" --stage launch --owner-ip 192.0.2.7 --admin-public
reset; T_LOGIN=1; no "admin login not set up" "admin login" --stage launch --admin-public
reset; no "placeholder with an address" "no meaning" --stage placeholder --owner-ip 192.0.2.7
reset; T_HEAD=$(printf '2%.0s' {1..40}); no "another commit" "not the approved" --stage placeholder
reset; T_DIRTY=" M caddy/Caddyfile"; no "local changes" "local changes" --stage placeholder
reset; T_A=198.51.100.1; no "DNS elsewhere" "A record" --stage placeholder
reset; T_AAAA=2001:db8::1; no "an AAAA record" "AAAA" --stage placeholder
reset; rm "$W/legal/identity.env"; no "no legal details" "legal details" --stage placeholder
reset; T_READY=1; no "app not ready" "not running and ready" --stage preview --owner-ip 192.0.2.7
reset; T_RELEASE=1; no "release check fails" "release content check" --stage launch --admin-public
reset; echo result=failed >"$W/spool/status"; no "last backup failed" "backup did not succeed" --stage launch --admin-public

# Failures after the switch: everything goes back.
undone() { local d="$1"; shift; t "$d: fails" not go "$@"; t "$d: not recorded as published" test ! -e "$W/legal/published"; t "$d: settings and pages restored" restored; t "$d: no leftovers" no_leftovers; }
reset; T_HEALTH=unhealthy; undone "Caddy unhealthy" --stage placeholder
reset; T_CERT=1; undone "no trusted certificate" --stage placeholder
reset; T_CODE=502; undone "site answers 502" --stage placeholder
reset; T_VERIFY=3; undone "verify.sh fails" --stage placeholder
reset; undone "launch still shows the placeholder" --stage launch --admin-public
reset; T_FRONT="<h1>Portfolio</h1>"; export T_ADMIN_CODE=200; undone "/admin open although owner-only" --stage launch --owner-ip 192.0.2.7
reset; T_VALIDATE=1; t "invalid Caddyfile: fails" not go --stage placeholder
t "invalid Caddyfile: live .env untouched"       test "$(cat "$I/caddy/.env")" = "$env_start"
t "invalid Caddyfile: old page back"             grep -qx old-page "$W/legal/public/datenschutz.html"

echo
echo "$P passed, $F failed"
[ "$F" = 0 ]
