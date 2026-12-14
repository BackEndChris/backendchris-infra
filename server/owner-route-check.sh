#!/usr/bin/env bash
# Owner-side check of the portfolio route and the legal-page contract (P1-B), run from the
# owner's own computer, not on the server, and without sudo. It talks to the server over
# HTTPS with certificate verification ON, using Caddy's private root certificate:
#
#   bash server/owner-route-check.sh <server-ip> <root-certificate-file> [domain]
#
# Windows Git Bash (curl uses Schannel): OWNER_CHECK_CURL_OPTS=--ssl-revoke-best-effort
# Nothing is written, nothing private is printed. The server address is an argument and is
# never stored. Every check is fail-closed: a missing answer, header or file is a FAIL.
# Exit code = number of failures.
#
# What it verifies (docs/phase-1.md, "Legal route contract checks"):
#   / and the app pages come from the app (200, six security headers once each, no cookies)
#   /impressum and /datenschutz come from Caddy (200 HTML, fictional PRIVATE-TEST marker,
#     no [PLACEHOLDER], no cookies, no scripts or third-party files, headers once)
#   /privacy answers 308 with the relative Location /datenschutz, which ends in 200
#   the footer of / links both legal pages; HEAD works; the sitemap lists none of them
#   unknown path 404; www and HTTP redirect; a client without the CA, and a request by
#   IP address, get nothing; ports 8000, 5432 and 2019 are closed from here
#
# Overrides for tests (server/tests/test_owner_route_check.sh):
#   OWNER_CHECK_PORT (443), OWNER_CHECK_HTTP_PORT (80), OWNER_CHECK_CLOSED_PORTS ("8000 5432 2019"),
#   OWNER_CHECK_CURL_OPTS
# OWNER_CHECK_ADMIN=off: /admin must answer 404 (no account). =on: the login page must answer,
# refuse other origins and refuse a body over 10 MB. Neither uses up a login attempt. Unset: skipped.
set -u

IP="${1:-}"; CA="${2:-}"; DOMAIN="${3:-backendchris.dev}"
PORT="${OWNER_CHECK_PORT:-443}"; HPORT="${OWNER_CHECK_HTTP_PORT:-80}"
CLOSED="${OWNER_CHECK_CLOSED_PORTS:-8000 5432 2019}"
# shellcheck disable=SC2206
EXTRA=(${OWNER_CHECK_CURL_OPTS:-})
[[ "$IP" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "usage: owner-route-check.sh <server-ipv4> <root-certificate-file> [domain]" >&2; exit 2; }
[ -s "$CA" ] && grep -q 'BEGIN CERTIFICATE' "$CA" && ! grep -q 'PRIVATE KEY' "$CA" || { echo "the second argument must be a public root certificate file" >&2; exit 2; }
[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ ]] || { echo "bad domain" >&2; exit 2; }
command -v curl >/dev/null || { echo "curl is required" >&2; exit 2; }

FAILS=0
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
check() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
RES=(--resolve "$DOMAIN:$PORT:$IP" --resolve "www.$DOMAIN:$PORT:$IP" --resolve "$DOMAIN:$HPORT:$IP" --resolve "www.$DOMAIN:$HPORT:$IP")
cv() { curl -sS --max-time 15 --cacert "$CA" "${EXTRA[@]}" "${RES[@]}" "$@"; }
BASE="https://$DOMAIN:$PORT"; WWWBASE="https://www.$DOMAIN:$PORT"
if [ "$PORT" = 443 ]; then BASE="https://$DOMAIN"; WWWBASE="https://www.$DOMAIN"; fi

fetch() { # fetch <name> <path>: body to $TMP/<name>.body, headers to $TMP/<name>.head, status to $TMP/<name>.code
  cv -o "$TMP/$1.body" -D "$TMP/$1.head" -w '%{http_code}' "$BASE$2" >"$TMP/$1.code" 2>/dev/null || echo 000 >"$TMP/$1.code"
  tr -d '\r' <"$TMP/$1.head" >"$TMP/$1.h" 2>/dev/null || : >"$TMP/$1.h"
}
code() { cat "$TMP/$1.code" 2>/dev/null; }
hcount() { grep -ciE "^$2:" "$TMP/$1.h" 2>/dev/null; } # exact count of a header
has_once() { [ "$(hcount "$1" "$2")" = 1 ]; }
SEC_ALL=(strict-transport-security x-frame-options x-content-type-options referrer-policy content-security-policy permissions-policy)
SEC_CADDY=(strict-transport-security x-frame-options x-content-type-options referrer-policy)

echo "== Portfolio pages (from the app, through Caddy)"
fetch home /
check "/ answers 200" test "$(code home)" = 200
check "/ is HTML" grep -qiE '^content-type: *text/html' "$TMP/home.h"
for h in "${SEC_ALL[@]}"; do check "/ has $h exactly once" has_once home "$h"; done
check "/ sets no cookie" test "$(hcount home set-cookie)" = 0
check "/ shows the fictional app content ([PLACEHOLDER])" grep -qF '[PLACEHOLDER]' "$TMP/home.body"
check "the footer of / links /impressum" grep -qE 'href="/impressum"' "$TMP/home.body"
check "the footer of / links /datenschutz" grep -qE 'href="/datenschutz"' "$TMP/home.body"
fetch health /health; check "/health answers 200" test "$(code health)" = 200
fetch ready /ready
check "/ready answers 200 and reports ready" bash -c "[ \"\$(cat '$TMP/ready.code')\" = 200 ] && grep -q ready '$TMP/ready.body'"

echo "== Legal pages (from Caddy, before the app)"
for page in impressum datenschutz; do
  fetch "$page" "/$page"
  check "/$page answers 200 as HTML" bash -c "[ \"\$(cat '$TMP/$page.code')\" = 200 ] && grep -qiE '^content-type: *text/html' '$TMP/$page.h'"
  for h in "${SEC_CADDY[@]}"; do check "/$page has $h exactly once" has_once "$page" "$h"; done
  check "/$page has no second content-security-policy" bash -c "[ \$(grep -ciE '^content-security-policy:' '$TMP/$page.h') -le 1 ]"
  check "/$page sets no cookie" test "$(hcount "$page" set-cookie)" = 0
  check "/$page carries the fictional marker (PRIVATE-TEST)" grep -qF PRIVATE-TEST "$TMP/$page.body"
  check "/$page holds no app placeholder text" bash -c "! grep -qF '[PLACEHOLDER]' '$TMP/$page.body'"
  check "/$page loads no script or third-party file" bash -c "! grep -qiE '<script|<iframe|(src|srcset)=\"(https?:)?//' '$TMP/$page.body' && ! grep -qiE '<link[^>]+href=\"(https?:)?//' '$TMP/$page.body'"
done

echo "== /privacy redirect (from the app, passed through)"
cv -o /dev/null -D "$TMP/privacy.head" -w '%{http_code}' "$BASE/privacy" >"$TMP/privacy.code" 2>/dev/null || echo 000 >"$TMP/privacy.code"
tr -d '\r' <"$TMP/privacy.head" >"$TMP/privacy.h" 2>/dev/null || : >"$TMP/privacy.h"
check "/privacy answers 308" test "$(code privacy)" = 308
check "Location is exactly /datenschutz (relative)" bash -c "grep -iE '^location:' '$TMP/privacy.h' | tr -d ' \r' | grep -qix 'location:/datenschutz'"
check "following /privacy ends in 200" bash -c "[ \"\$(curl -sS --max-time 15 --cacert '$CA' ${EXTRA[*]:-} --resolve '$DOMAIN:$PORT:$IP' -L -o /dev/null -w '%{http_code}' '$BASE/privacy')\" = 200 ]"

echo "== HEAD requests"
for pair in "/:200" "/impressum:200" "/datenschutz:200" "/privacy:308"; do
  path="${pair%%:*}"; want="${pair##*:}"
  check "HEAD $path answers $want" bash -c "[ \"\$(curl -sS --max-time 15 --cacert '$CA' ${EXTRA[*]:-} --resolve '$DOMAIN:$PORT:$IP' -I -o /dev/null -w '%{http_code}' '$BASE$path')\" = $want ]"
done

echo "== Sitemap and unknown paths"
fetch sitemap /sitemap.xml
check "/sitemap.xml answers 200" test "$(code sitemap)" = 200
check "the sitemap lists neither legal page nor /privacy" bash -c "! grep -qiE 'impressum|datenschutz|privacy' '$TMP/sitemap.body'"
fetch nope /definitely-not-a-page
check "an unknown path answers 404" test "$(code nope)" = 404

echo "== Redirects"
check "www redirects (301) to the main domain, keeping path and query" bash -c "
  o=\"\$(curl -sS --max-time 15 --cacert '$CA' ${EXTRA[*]:-} --resolve 'www.$DOMAIN:$PORT:$IP' -o /dev/null -w '%{http_code} %{redirect_url}' '$WWWBASE/x?y=1')\" || exit 1
  [ \"\${o%% *}\" = 301 ] && case \"\${o#* }\" in https://$DOMAIN*/x?y=1) true ;; *) false ;; esac"
check "HTTP redirects (301) to HTTPS" bash -c "
  o=\"\$(curl -sS --max-time 15 --resolve '$DOMAIN:$HPORT:$IP' -o /dev/null -w '%{http_code} %{redirect_url}' 'http://$DOMAIN:$HPORT/')\" || exit 1
  [ \"\${o%% *}\" = 301 ] && case \"\${o#* }\" in https://$DOMAIN*) true ;; *) false ;; esac"

case "${OWNER_CHECK_ADMIN:-}" in
  off) echo "== Admin (no account yet)"
    fetch admin /admin/login; check "/admin/login answers 404" test "$(code admin)" = 404 ;;
  on) echo "== Admin"
    fetch admin /admin/login
    check "/admin/login answers 200" test "$(code admin)" = 200
    for h in "${SEC_ALL[@]}"; do check "/admin/login has $h exactly once" has_once admin "$h"; done
    check "the login page sets no cookie before a login" test "$(hcount admin set-cookie)" = 0
    fetch dash /admin
    check "/admin without a session redirects to the login" bash -c "[ \"\$(cat '$TMP/dash.code')\" = 303 ] && grep -qiE '^location: */admin/login' '$TMP/dash.h'"
    post() { cv -o /dev/null -w '%{http_code}' "$@" "$BASE/admin/login" 2>/dev/null; }
    check "a login posted by another site is refused (403)" test "$(post -H 'Sec-Fetch-Site: cross-site' --data 'email=x')" = 403
    check "a login posted from another origin is refused (403)" test "$(post -H 'Origin: https://example.invalid' --data 'email=x')" = 403
    head -c 11000000 /dev/zero | tr '\0' a >"$TMP/big"
    check "a body over 10 MB is refused (413)" test "$(post -H 'Sec-Fetch-Site: same-origin' -H 'Content-Type: application/x-www-form-urlencoded' -H 'Expect:' --data-binary "@$TMP/big")" = 413 ;;
  "") ;;
  *) fail "OWNER_CHECK_ADMIN must be on or off" ;;
esac

echo "== Private access"
check "a client without the private CA is refused by certificate verification" bash -c "
  curl -sS --max-time 15 ${EXTRA[*]:-} --resolve '$DOMAIN:$PORT:$IP' -o /dev/null '$BASE/' 2>/dev/null; c=\$?; [ \$c -ne 0 ]"
check "a request by IP address gets no answer" bash -c "
  o=\"\$(curl -sk --max-time 8 -o /dev/null -w '%{http_code}' 'https://$IP:$PORT/' 2>/dev/null)\"; [ \"\$o\" = 000 ]"
for p in $CLOSED; do
  check "port $p is closed from here" bash -c "! timeout 4 bash -c '</dev/tcp/$IP/$p' 2>/dev/null"
done

echo
if [ "$FAILS" = 0 ]; then echo "OWNER ROUTE CHECK PASSED: 0 failures."; else echo "OWNER ROUTE CHECK FAILED: $FAILS failure(s)." >&2; fi
exit "$FAILS"
