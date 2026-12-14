#!/usr/bin/env bash
# Runtime test of caddy/compose.yml on a local Docker host.
#
# Starts the real Caddy stack with DOMAIN=localhost, so Caddy uses its own
# internal CA and never contacts Let's Encrypt. Checks health, the reserved
# address 172.30.0.2 (including when app containers start first), resource
# limits, IPv4-only ports, headers, redirects and certificate persistence.
#
# Needs: Docker with Compose, curl, free ports 80 and 443, no existing
# 'web' network or caddy_* volumes. Removes everything it created.
# Usage (from the repo root): bash caddy/tests/test_runtime.sh
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: don't rewrite container paths
cd "$(dirname "$0")/.." || exit 1
if [ -e .env ]; then echo "caddy/.env exists; refusing to overwrite it." >&2; exit 1; fi
# The stack needs 172.30.0.0/24 to itself; the Portfolio's rehearsal script uses the same range.
for n in $(docker network ls -q); do
  if docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' "$n" 2>/dev/null | grep -q ' 172\.30\.'; then
    echo "172.30.0.0/24 is already in use by another Docker network; run this when it is free." >&2; exit 1
  fi
done
# Public mode here (DOMAIN=localhost still uses the internal CA); private mode
# is tested at the end.
printf 'DOMAIN=localhost\nACME_EMAIL=test@example.com\nSITE_MODE=public\nLEGAL_PAGES=test\n' > .env
# Legal pages rendered from made-up details.
LEGAL="$(mktemp -d ./legal-test.XXXXXX)"
printf '%s=Testvalue\n' NAME STREET POSTCODE_CITY COUNTRY EMAIL MAIL_PROVIDER AUTHORITY_NAME AUTHORITY_ADDRESS >"$LEGAL/identity.env"
LEGAL_BASE="$LEGAL" bash ../server/render-legal.sh >/dev/null || { echo "could not render test pages" >&2; rm -rf "$LEGAL" .env; exit 1; }
# On the server the pages are root's, like Caddy. Here they belong to the test
# user, and Caddy (without DAC_OVERRIDE) needs them readable.
chmod 755 "$LEGAL" "$LEGAL/public"; chmod 644 "$LEGAL/public/"*.html
# Pages must be readable again after every render.
readable() { chmod 755 "$LEGAL" "$LEGAL/public" "$LEGAL/private-test"; chmod 644 "$LEGAL"/public/*.html "$LEGAL"/private-test/*.html 2>/dev/null; true; }
render() { LEGAL_BASE="$LEGAL" bash ../server/render-legal.sh "$@" >/dev/null; local rc=$?; readable; return $rc; }
readable
export LEGAL_DIR="$LEGAL/public" LEGAL_TEST_DIR="$LEGAL/private-test"
cleanup() {
  docker rm -f bc-app1 bc-app2 bc-app3 bc-portfolio >/dev/null 2>&1
  docker compose down -v >/dev/null 2>&1
  docker network rm web >/dev/null 2>&1
  rm -f .env
  rm -rf "$LEGAL"
}
trap cleanup EXIT
P=0; F=0
ok()  { echo "PASS  $1"; P=$((P+1)); }
bad() { echo "FAIL  $1"; F=$((F+1)); }
t()   { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
ip_of() { docker inspect -f '{{(index .NetworkSettings.Networks "web").IPAddress}}' "$1" 2>/dev/null; }
wait_healthy() { for i in $(seq 1 30); do [ "$(docker inspect -f '{{.State.Health.Status}}' caddy-caddy-1 2>/dev/null)" = healthy ] && return 0; sleep 2; done; return 1; }
apps() { for n in 1 2 3; do docker run -d --rm --name "bc-app$n" --network web nginx:alpine >/dev/null || return 1; done; }
apps_rm() { docker rm -f bc-app1 bc-app2 bc-app3 >/dev/null 2>&1; }

echo "== validate"
t "caddy validate passes"                docker compose run --rm caddy caddy validate --config /etc/caddy/Caddyfile

echo "== start and health"
# Say why if it cannot even start: every later check would fail without a reason.
up_log="$(docker compose up -d 2>&1)" || printf '%s\n' "$up_log" | tail -n 8 | sed 's/^/      /'
t "caddy container becomes healthy (busybox wget -> admin API)" wait_healthy
t "caddy has reserved address 172.30.0.2" test "$(ip_of caddy-caddy-1)" = 172.30.0.2
t "memory limit 256M applied"            test "$(docker inspect -f '{{.HostConfig.Memory}}' caddy-caddy-1)" = 268435456
t "cpu limit 0.5 applied"                test "$(docker inspect -f '{{.HostConfig.NanoCpus}}' caddy-caddy-1)" = 500000000
PORTS="$(docker port caddy-caddy-1)"; echo "$PORTS" | sed 's/^/      /'
t "published ports are IPv4 only (no [::])" bash -c "! grep -q '\[::\]' <<<\"$PORTS\""
t "80, 443/tcp, 443/udp published"       bash -c "grep -q '^80/tcp' <<<\"$PORTS\" && grep -q '^443/tcp' <<<\"$PORTS\" && grep -q '^443/udp' <<<\"$PORTS\""

echo "== image and privileges"
PIN="$(grep -oE 'caddy:[0-9.]+-alpine@sha256:[0-9a-f]{64}' compose.yml)"
t "runs the pinned version and digest"   test "$(docker inspect -f '{{.Config.Image}}' caddy-caddy-1)" = "$PIN"
t "no-new-privileges set"                bash -c "docker inspect -f '{{json .HostConfig.SecurityOpt}}' caddy-caddy-1 | grep -q 'no-new-privileges'"
t "all capabilities dropped"             test "$(docker inspect -f '{{json .HostConfig.CapDrop}}' caddy-caddy-1)" = '["ALL"]'
# 0x400 is bit 10, NET_BIND_SERVICE, and nothing else.
t "process holds only NET_BIND_SERVICE"  bash -c "docker exec caddy-caddy-1 grep -q '^CapEff:[[:space:]]*0000000000000400$' /proc/1/status"
t "only 80, 443/tcp and 443/udp published" test "$(docker port caddy-caddy-1 | cut -d' ' -f1 | sort -u | tr '\n' ' ')" = "443/tcp 443/udp 80/tcp "

echo "== admin API"
ADMIN="$(docker exec caddy-caddy-1 netstat -ltn | awk '$4 ~ /:2019$/ {print $4}')"
t "admin API listens on loopback only"   bash -c "[ -n '$ADMIN' ] && ! grep -vE '^(127\.0\.0\.1|::1):2019$' <<<'$ADMIN'"
port_open() { docker run --rm --network web --entrypoint nc "$PIN" -z -w 5 172.30.0.2 "$1"; }
t "another container on 'web' reaches port 443" port_open 443
no_admin() { ! port_open 2019; }
t "but not the admin API port"           no_admin

echo "== only the placeholder is served"
t "site folder holds only index.html"    test "$(ls -A site)" = index.html
code() { curl -sk --path-as-is -o /dev/null -w '%{http_code}' "$@"; }
for path in /.env /identity.env /impressum.html /legal/ /Caddyfile /compose.yml /data/ /config/ /portfolio /admin /../etc/passwd /%2e%2e/etc/passwd; do
  t "$path is not served"                bash -c "c=\$(curl -sk --path-as-is -o /dev/null -w '%{http_code}' 'https://localhost$path'); [ \"\$c\" = 404 ] || [ \"\$c\" = 400 ]"
done
for page in impressum datenschutz; do
  t "/$page is served with the filled-in details" bash -c "curl -sk https://localhost/$page | grep -q Testvalue"
done
t "legal pages carry the security headers" bash -c "curl -skI https://localhost/impressum | grep -qi '^strict-transport-security'"
t "front page links both legal pages"    bash -c "p=\$(curl -sk https://localhost/); grep -q 'href=\"/impressum\"' <<<\"\$p\" && grep -q 'href=\"/datenschutz\"' <<<\"\$p\""
render --private-test
t "fictional pages rendered while public change nothing visitors see" bash -c "p=\$(curl -sk https://localhost/impressum); grep -q Testvalue <<<\"\$p\" && ! grep -q PRIVATE-TEST <<<\"\$p\""
t "POST is refused"                      test "$(code -X POST https://localhost/)" = 405
t "unknown host name gets no content over http" test -z "$(curl -s -H 'Host: other.example' http://localhost/)"
t "unknown host name gets no https"      bash -c "! curl -sk --resolve other.example:443:127.0.0.1 https://other.example/"
ADAPTED="$(docker exec caddy-caddy-1 caddy adapt --config /etc/caddy/Caddyfile 2>/dev/null)"
t "configuration proxies to nothing"     bash -c "[ -n \"\$1\" ] && ! grep -q reverse_proxy <<<\"\$1\"" _ "$ADAPTED"

echo "== certificate check script"
CA="$(mktemp ./ca.XXXXXX)"; docker exec caddy-caddy-1 cat /data/caddy/pki/authorities/local/root.crt >"$CA"
# curl on this host, trusting only that CA (Windows' Schannel also wants a revocation list, which it has none of).
REVOKE=""; curl --version | grep -q Schannel && REVOKE=--ssl-revoke-best-effort
verified_curl() { curl -sf $REVOKE --cacert "$CA" https://localhost/; }   # t() discards the body
t "curl verifies the site with the private CA" verified_curl
cert_check() { bash ../server/check-cert.sh localhost --connect 127.0.0.1:443 "$@"; }
t "passes with a trusted, fresh certificate" cert_check --cafile "$CA"
t "fails on an untrusted certificate"    bash -c "! bash ../server/check-cert.sh localhost --connect 127.0.0.1:443"
t "fails when too little lifetime is left" bash -c "! bash ../server/check-cert.sh localhost --connect 127.0.0.1:443 --cafile '$CA' --min-left 101"
t "fails with nothing listening"         bash -c "! bash ../server/check-cert.sh localhost --connect 127.0.0.1:1 --cafile '$CA'"
rm -f "$CA"

echo "== HTTP behaviour"
t "https://localhost answers 200 with placeholder" bash -c "curl -sk https://localhost/ | grep -q 'Nothing to see here yet'"
H="$(curl -skI https://localhost/)"
t "HSTS header present"                  bash -c "grep -qi '^strict-transport-security: max-age=31536000' <<<\"$H\""
t "X-Frame-Options DENY"                 bash -c "grep -qi '^x-frame-options: DENY' <<<\"$H\""
t "nosniff header"                       bash -c "grep -qi '^x-content-type-options: nosniff' <<<\"$H\""
t "Server header removed"                bash -c "! grep -qi '^server:' <<<\"$H\""
t "http redirects to https"              bash -c "curl -sI http://localhost/ | grep -qi '^location: https://localhost/'"
t "www redirects to main domain"         bash -c "curl -skI --resolve www.localhost:443:127.0.0.1 https://www.localhost/x | grep -qi '^location: https://localhost/x'"
CERTS1="$(docker compose logs caddy 2>&1 | grep -c 'certificate obtained successfully')"

echo "== startup order (fix for reserved address)"
docker compose stop >/dev/null 2>&1
t "apps start on 'web' while Caddy is stopped" apps
for n in 1 2 3; do echo "      bc-app$n -> $(ip_of bc-app$n)"; done
t "no app got an address below .128"     bash -c "for n in 1 2 3; do o=\$(docker inspect -f '{{(index .NetworkSettings.Networks \"web\").IPAddress}}' bc-app\$n | cut -d. -f4); [ \"\$o\" -ge 128 ] || exit 1; done"
docker compose start >/dev/null 2>&1
t "Caddy restarts healthy after apps"    wait_healthy
t "Caddy still has 172.30.0.2"           test "$(ip_of caddy-caddy-1)" = 172.30.0.2
docker compose down >/dev/null 2>&1      # network stays: apps are still attached
docker compose up -d >/dev/null 2>&1
t "Caddy recreated (down/up) with apps running is healthy" wait_healthy
t "recreated Caddy has 172.30.0.2"       test "$(ip_of caddy-caddy-1)" = 172.30.0.2
apps_rm

echo "== persistence (certificates live in caddy_data)"
docker compose down >/dev/null 2>&1; docker compose up -d >/dev/null 2>&1; wait_healthy
CERTS2="$(docker compose logs caddy 2>&1 | grep -c 'certificate obtained successfully')"
echo "      certificates obtained: first start=$CERTS1, after down/up=$CERTS2"
t "first start obtained certificates"    test "$CERTS1" -ge 1
t "down/up reused certificates (none obtained)" test "$CERTS2" -eq 0
serial() { openssl s_client -connect 127.0.0.1:443 -servername localhost </dev/null 2>/dev/null | openssl x509 -noout -serial; }
id_of() { docker inspect -f '{{.Id}}' caddy-caddy-1; }
S1="$(serial)"; I1="$(id_of)"
t "a certificate serial can be read"     test -n "$S1"
docker compose restart >/dev/null 2>&1; wait_healthy
t "same certificate after restart"       test "$(serial)" = "$S1"
docker compose up -d --force-recreate >/dev/null 2>&1; wait_healthy
t "container was replaced"               test "$(id_of)" != "$I1"
t "same certificate after replacement"   test "$(serial)" = "$S1"

echo "== release gate: no legal pages, no site"
mv "$LEGAL/public/datenschutz.html" "$LEGAL/datenschutz.keep"
docker compose up -d --force-recreate >/dev/null 2>&1; sleep 5
t "nothing is served without the privacy page" bash -c "! curl -skf --max-time 5 https://localhost/"
t "the log says why"                     bash -c "docker compose logs caddy 2>&1 | grep -q 'missing legal page: datenschutz'"
mv "$LEGAL/datenschutz.keep" "$LEGAL/public/datenschutz.html"
docker compose up -d --force-recreate >/dev/null 2>&1; wait_healthy
t "serves again once the page is back"   bash -c "curl -skf https://localhost/ >/dev/null"

echo "== private mode: only OWNER_IP is answered"
OWNER=172.30.0.9; STRANGER=172.30.0.10
# mode <.env lines...>: rewrite .env and recreate Caddy.
mode() { printf '%s\n' DOMAIN=qual.test ACME_EMAIL=test@example.com "$@" > .env
  docker compose up -d --force-recreate >/dev/null 2>&1; sleep 5; }
from() { local ip="$1"; shift; docker run --rm --network web --ip "$ip" --entrypoint curl nginx:alpine \
  -sk --max-time 10 --resolve qual.test:443:172.30.0.2 --resolve www.qual.test:443:172.30.0.2 \
  --resolve qual.test:80:172.30.0.2 "$@"; }
# No bytes at all, not even a redirect or an error page. curl reports the dropped
# connection as 52 or 56, or as 92 (stream closed) over HTTP/2.
silent() { local out; out="$(from "$STRANGER" -i "$@")"; local rc=$?; [ -z "$out" ] && { [ $rc -eq 52 ] || [ $rc -eq 56 ] || [ $rc -eq 92 ]; }; }
mode SITE_MODE=private OWNER_IP=$OWNER
t "owner gets the placeholder"           bash -c "grep -q 'Nothing to see here yet' <<<\"\$1\"" _ "$(from $OWNER https://qual.test/)"
t "owner sees fictional legal pages"     bash -c "grep -q PRIVATE-TEST <<<\"\$1\"" _ "$(from $OWNER https://qual.test/impressum)"
t "certificate is from Caddy's own CA"   bash -c "grep -q 'Caddy Local Authority' <<<\"\$1\"" _ "$(from $OWNER -v -o /dev/null https://qual.test/ 2>&1)"
ADAPTED="$(docker exec caddy-caddy-1 caddy adapt --config /etc/caddy/Caddyfile 2>/dev/null)"
t "no public certificate issuer configured" bash -c "grep -q '\"module\":\"internal\"' <<<\"\$1\" && ! grep -qE '\"module\":\"(acme|zerossl)\"' <<<\"\$1\"" _ "$ADAPTED"
t "stranger gets nothing over https"     silent https://qual.test/
t "stranger gets no legal page"          silent https://qual.test/impressum
t "stranger gets nothing from www"       silent https://www.qual.test/
t "stranger gets nothing over HTTP/1.1"  silent --http1.1 https://qual.test/
t "stranger gets nothing over http"      silent http://qual.test/
t "stranger gets nothing by IP address"  silent http://172.30.0.2/
t "forged X-Forwarded-For changes nothing" silent -H "X-Forwarded-For: $OWNER" https://qual.test/
t "the published port drops this host"   bash -c "! curl -skf --max-time 10 --resolve qual.test:443:127.0.0.1 https://qual.test/"
docker restart caddy-caddy-1 >/dev/null 2>&1; sleep 5
t "still closed to strangers after a restart" silent https://qual.test/
t "still open to the owner after a restart"   from $OWNER -f -o /dev/null https://qual.test/

echo "== private mode: Portfolio route"
docker run -d --rm --name bc-portfolio --network web --network-alias portfolio-app "$PIN" caddy respond --listen :8000 --body portfolio-stub >/dev/null
mode SITE_MODE=private OWNER_IP=$OWNER FRONT=portfolio
t "owner reaches the Portfolio"          test "$(from $OWNER https://qual.test/)" = portfolio-stub
t "stranger gets nothing from it"        silent https://qual.test/
t "legal pages still come from Caddy"    bash -c "grep -q PRIVATE-TEST <<<\"\$1\"" _ "$(from $OWNER https://qual.test/datenschutz)"
docker rm -f bc-portfolio >/dev/null 2>&1

echo "== public mode: placeholder, preview, launch"
# app.localhost gets Caddy's own certificate, so nothing contacts Let's Encrypt.
pub() { mode "$@"; sed -i 's/^DOMAIN=.*/DOMAIN=app.localhost/' .env; docker compose up -d --force-recreate >/dev/null 2>&1; sleep 5; }
get() { local ip="$1"; shift; docker run --rm --network web --ip "$ip" --entrypoint curl nginx:alpine \
  -sk --max-time 10 --resolve app.localhost:443:172.30.0.2 "$@"; }
# A stand-in app that shows what reaches it and sets a cookie as the admin login does.
cat >"$LEGAL/app.Caddyfile" <<'STUB'
{
	admin off
	auto_https off
}
:8000 {
	header Set-Cookie "__Secure-admin_session=abc; Path=/admin; Secure; HttpOnly; SameSite=Strict"
	header Cache-Control no-store
	respond "portfolio-stub|origin={http.request.header.Origin}|fetch={http.request.header.Sec-Fetch-Site}|cookie={http.request.header.Cookie}|xff={http.request.header.X-Forwarded-For}|host={http.request.host}"
}
STUB
chmod 644 "$LEGAL/app.Caddyfile"
docker run -d --rm --name bc-portfolio --network web --network-alias portfolio-app -v "$PWD/${LEGAL#./}/app.Caddyfile:/app.Caddyfile:ro" \
  "$PIN" caddy run --config /app.Caddyfile --adapter caddyfile >/dev/null
closed() { ! get "$STRANGER" -f -o /dev/null https://app.localhost/; }
has() { grep -q "$2" <<<"$(get "$1" https://app.localhost$3)"; }
pub SITE_MODE=public FRONT=preview OWNER_IP=$OWNER
t "preview: a visitor gets the placeholder"        has $STRANGER 'Nothing to see here yet' /
t "preview: a visitor cannot reach the app"        bash -c '! grep -q portfolio-stub <<<"$1"' _ "$(get $STRANGER https://app.localhost/admin)"
t "preview: the owner reaches the app"             has $OWNER portfolio-stub /admin
t "preview: a forged X-Forwarded-For does not"     bash -c '! grep -q portfolio-stub <<<"$1"' _ "$(get $STRANGER -H "X-Forwarded-For: $OWNER" https://app.localhost/)"
t "preview: legal pages for everyone"              has $STRANGER Testvalue /impressum
pub SITE_MODE=public FRONT=portfolio
t "launch without PUBLIC_APP serves nothing"       closed
pub SITE_MODE=public FRONT=portfolio PUBLIC_APP=yes ADMIN_ACCESS=public
t "launch with the placeholder notice serves nothing" closed
render --app
pub SITE_MODE=public FRONT=portfolio PUBLIC_APP=yes
t "launch with owner-only /admin needs OWNER_IP"   closed
pub SITE_MODE=public FRONT=portfolio PUBLIC_APP=yes ADMIN_ACCESS=everyone OWNER_IP=$OWNER
t "launch with a misspelled ADMIN_ACCESS serves nothing" closed
pub SITE_MODE=public FRONT=portfolio PUBLIC_APP=yes OWNER_IP=$OWNER
t "launch: a visitor reaches the app"              has $STRANGER portfolio-stub /
status() { local ip="$1" path="$2"; shift 2; get "$ip" --path-as-is -o /dev/null -w '%{http_code}' "$@" "https://app.localhost$path"; }
for p in /admin /admin/login /ADMIN/login /%61dmin/login //admin/login /x/../admin/login; do
  t "owner-only: a visitor gets 404 for $p"        test "$(status $STRANGER "$p")" = 404
done
t "owner-only: a visitor cannot post a login"      test "$(status $STRANGER /admin/login -d a=b)" = 404
t "owner-only: a forged X-Forwarded-For does not help" test "$(status $STRANGER /admin -H "X-Forwarded-For: $OWNER")" = 404
t "owner-only: the owner reaches /admin"           has $OWNER portfolio-stub /admin/login
seen="$(get $OWNER -D - -H 'Origin: https://app.localhost' -H 'Sec-Fetch-Site: same-origin' -H 'Cookie: __Secure-admin_session=xyz' \
  -H "X-Forwarded-For: 203.0.113.200" https://app.localhost/admin)"
for want in 'origin=https://app.localhost' 'fetch=same-origin' 'cookie=__Secure-admin_session=xyz' "xff=$OWNER|" 'host=app.localhost'; do
  t "the app receives $want"                       grep -qF "$want" <<<"$seen"
done
t "the session cookie arrives unchanged"           grep -qiF 'set-cookie: __Secure-admin_session=abc; Path=/admin; Secure; HttpOnly; SameSite=Strict' <<<"$seen"
t "the app's no-store is kept"                     grep -qi '^cache-control: no-store' <<<"$seen"
t "security headers appear once"                   test "$(grep -ci '^x-frame-options:' <<<"$seen")" = 1
pub SITE_MODE=public FRONT=portfolio PUBLIC_APP=yes ADMIN_ACCESS=public
t "open admin: a visitor reaches the login"        has $STRANGER portfolio-stub /admin/login
t "launch: legal pages still come from Caddy"      has $STRANGER Testvalue /datenschutz
big="$(docker run --rm --network web --entrypoint sh nginx:alpine -c 'head -c 11000000 /dev/zero | curl -sk --resolve app.localhost:443:172.30.0.2 --data-binary @- -o /dev/null -w "%{http_code}" https://app.localhost/admin')"
t "launch: an 11 MB upload is refused"             test "$big" = 413
render
docker rm -f bc-portfolio >/dev/null 2>&1

echo "== fail closed: bad settings serve nothing"
# refused <description> <.env lines...>
refused() { local d="$1"; shift; mode "$@"
  t "$d" bash -c "! docker run --rm --network web --ip $OWNER --entrypoint curl nginx:alpine -sk --max-time 5 -o /dev/null --resolve qual.test:443:172.30.0.2 https://qual.test/"; }
refused "private without OWNER_IP"       SITE_MODE=private
refused "OWNER_IP as a range"            SITE_MODE=private OWNER_IP=0.0.0.0/0
refused "OWNER_IP of 0.0.0.0"            SITE_MODE=private OWNER_IP=0.0.0.0
refused "empty SITE_MODE"                SITE_MODE= OWNER_IP=$OWNER
refused "misspelled SITE_MODE"           SITE_MODE=pubic OWNER_IP=$OWNER
echo PRIVATE-TEST >>"$LEGAL/public/impressum.html"
refused "public with fictional pages"    SITE_MODE=public
render
refused "preview without OWNER_IP"       SITE_MODE=public FRONT=preview
refused "unknown public FRONT"           SITE_MODE=public FRONT=other
refused "misspelled LEGAL_PAGES"         SITE_MODE=private OWNER_IP=$OWNER LEGAL_PAGES=reel
mode SITE_MODE=private OWNER_IP=$OWNER LEGAL_PAGES=real
t "owner can preview the real pages privately" bash -c "grep -q Testvalue <<<\"\$1\"" _ "$(from $OWNER https://qual.test/impressum)"
t "a stranger cannot"                          silent https://qual.test/impressum
refused "unknown FRONT"                  SITE_MODE=private OWNER_IP=$OWNER FRONT=other
mode OWNER_IP=$OWNER
t "no SITE_MODE means private: stranger gets nothing" silent https://qual.test/
t "no SITE_MODE means private: owner is answered"     from $OWNER -f -o /dev/null https://qual.test/

echo
echo "$P passed, $F failed"
exit "$F"
