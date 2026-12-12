#!/usr/bin/env bash
# Tests for server/owner-route-check.sh against a local fake origin (fake_owner_route_server.py)
# with a throwaway CA. They show that every check passes on a correct contract and that each
# deliberate defect makes it fail. They do NOT show that the real Caddy and app behave: only
# the live run from the owner's computer does. Needs bash, curl, openssl, python3. For example:
#   docker run --rm -v "$PWD:/repo:ro" ubuntu:24.04 bash -c \
#     'apt-get update -qq && apt-get install -y -qq curl openssl python3 >/dev/null; bash /repo/server/tests/test_owner_route_check.sh'
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../owner-route-check.sh"
WORK="$(mktemp -d)"; SRV=""
trap '[ -z "$SRV" ] || kill "$SRV" 2>/dev/null; rm -rf "$WORK"' EXIT
PASSED=0; FAILED=0
t() { local name="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "ok    $name"; PASSED=$((PASSED + 1)); else echo "FAIL  $name"; FAILED=$((FAILED + 1)); fi; }
HP=18443; PP=18080
cd "$WORK" || exit 1
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -subj "/CN=test ca" -days 2 >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -keyout srv.key -out srv.csr -subj "/CN=qual.test" >/dev/null 2>&1
printf 'subjectAltName=DNS:qual.test,DNS:www.qual.test\n' >san.ext
openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out srv.crt -days 2 -extfile san.ext >/dev/null 2>&1

start() { # start <modes>
  [ -z "$SRV" ] || { kill "$SRV" 2>/dev/null; wait "$SRV" 2>/dev/null; }
  FAKE_MODE="$1" python3 "$HERE/fake_owner_route_server.py" srv.crt srv.key "$HP" "$PP" >"$WORK/srv.out" 2>&1 &
  SRV=$!
  for _ in $(seq 1 50); do grep -q ready "$WORK/srv.out" 2>/dev/null && return 0; sleep 0.1; done
  return 1
}
check() { OWNER_CHECK_PORT=$HP OWNER_CHECK_HTTP_PORT=$PP OWNER_CHECK_CLOSED_PORTS="18991 18992" \
  bash "$SCRIPT" 127.0.0.1 "${CA_FILE:-$WORK/ca.crt}" qual.test; }
exit_is() { local want="$1" rc=0; shift; "$@" >/dev/null 2>&1 || rc=$?; [ "$rc" = "$want" ]; }
fails() { local rc=0; check >/dev/null 2>&1 || rc=$?; [ "$rc" -ge 1 ] && [ "$rc" -lt 100 ]; }
bad() { # bad <description> <mode> [expected FAIL text]
  start "$2" || { echo "FAIL  server for $2 did not start"; FAILED=$((FAILED + 1)); return; }
  t "$1 fails the check"                               fails
  [ -z "${3-}" ] || t "  and names it: $3"             bash -c "'$SCRIPT' >/dev/null 2>&1; OWNER_CHECK_PORT=$HP OWNER_CHECK_HTTP_PORT=$PP OWNER_CHECK_CLOSED_PORTS='18991 18992' bash '$SCRIPT' 127.0.0.1 '$WORK/ca.crt' qual.test 2>&1 | grep -F 'FAIL' | grep -qF -- \"\$1\"" _ "$3"
}

start "" || { echo "fake server did not start"; cat "$WORK/srv.out"; exit 1; }
t "a correct contract passes with 0 failures"          exit_is 0 check
t "  and the summary says so"                          bash -c "OWNER_CHECK_PORT=$HP OWNER_CHECK_HTTP_PORT=$PP OWNER_CHECK_CLOSED_PORTS='18991 18992' bash '$SCRIPT' 127.0.0.1 '$WORK/ca.crt' qual.test | grep -q 'PASSED: 0 failures'"
t "  and the server address is not echoed"             bash -c "OWNER_CHECK_PORT=$HP OWNER_CHECK_HTTP_PORT=$PP OWNER_CHECK_CLOSED_PORTS='18991 18992' bash '$SCRIPT' 127.0.0.1 '$WORK/ca.crt' qual.test | grep -c '127\\.0\\.0\\.1' | grep -qx 0"

bad "a duplicated security header on /"                dup_hsts "/ has strict-transport-security exactly once"
bad "a duplicated security header on a legal page"     dup_hsts_legal "/impressum has strict-transport-security"
bad "a missing CSP on /"                               no_csp "/ has content-security-policy"
bad "a cookie"                                         cookie "sets no cookie"
bad "legal pages without the fictional marker"         no_marker "carries the fictional marker"
bad "app placeholder text in a legal page"             placeholder_legal "holds no app placeholder"
bad "a script in a legal page"                         script_legal "loads no script"
bad "a third-party image in a legal page"              third_party "loads no script or third-party"
bad "a footer without the legal links"                 no_footer "the footer of /"
bad "/privacy answering 200 instead of 308"            privacy_200 "/privacy answers 308"
bad "/privacy with a 301"                              privacy_301 "/privacy answers 308"
bad "/privacy with an absolute Location"               privacy_abs "Location is exactly /datenschutz"
bad "a sitemap that lists a legal page"                sitemap_legal "the sitemap lists neither"
bad "an unknown path that answers 200"                 not_404 "unknown path answers 404"
bad "an app that is not ready"                         no_ready "/ready answers 200"
bad "no HTTP redirect"                                 no_http_redirect "HTTP redirects"
bad "an answer to a request by IP address"             by_ip "request by IP address gets no answer"

start ""
t "a wrong certificate file is refused (not a certificate)" exit_is 2 bash -c "echo x >'$WORK/bad.crt'; bash '$SCRIPT' 127.0.0.1 '$WORK/bad.crt'"
t "a private key as certificate file is refused"        exit_is 2 bash -c "bash '$SCRIPT' 127.0.0.1 '$WORK/ca.key'"
t "a hostname instead of an address is refused"         exit_is 2 bash -c "bash '$SCRIPT' qual.test '$WORK/ca.crt'"
t "no arguments are refused"                            exit_is 2 bash "$SCRIPT"
t "a server that is down fails every check"             bash -c "kill $SRV; wait $SRV 2>/dev/null; OWNER_CHECK_PORT=$HP OWNER_CHECK_HTTP_PORT=$PP OWNER_CHECK_CLOSED_PORTS='18991 18992' bash '$SCRIPT' 127.0.0.1 '$WORK/ca.crt' qual.test; [ \$? -ge 20 ]"
SRV=""
start ""
nc_pid=""; python3 -c "import socket,time; s=socket.socket(); s.bind(('127.0.0.1',18991)); s.listen(); time.sleep(20)" & nc_pid=$!
sleep 0.5
t "an open port that must be closed fails the check"    fails
kill "$nc_pid" 2>/dev/null

echo
echo "passed: $PASSED  failed: $FAILED"
[ "$FAILED" = 0 ]
