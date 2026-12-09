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
printf 'DOMAIN=localhost\nACME_EMAIL=test@example.com\n' > .env
cleanup() {
  docker rm -f bc-app1 bc-app2 bc-app3 >/dev/null 2>&1
  docker compose down -v >/dev/null 2>&1
  docker network rm web >/dev/null 2>&1
  rm -f .env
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
docker compose up -d >/dev/null 2>&1
t "caddy container becomes healthy (busybox wget -> admin API)" wait_healthy
t "caddy has reserved address 172.30.0.2" test "$(ip_of caddy-caddy-1)" = 172.30.0.2
t "memory limit 256M applied"            test "$(docker inspect -f '{{.HostConfig.Memory}}' caddy-caddy-1)" = 268435456
t "cpu limit 0.5 applied"                test "$(docker inspect -f '{{.HostConfig.NanoCpus}}' caddy-caddy-1)" = 500000000
PORTS="$(docker port caddy-caddy-1)"; echo "$PORTS" | sed 's/^/      /'
t "published ports are IPv4 only (no [::])" bash -c "! grep -q '\[::\]' <<<\"$PORTS\""
t "80, 443/tcp, 443/udp published"       bash -c "grep -q '^80/tcp' <<<\"$PORTS\" && grep -q '^443/tcp' <<<\"$PORTS\" && grep -q '^443/udp' <<<\"$PORTS\""

echo "== HTTP behaviour"
t "https://localhost answers 200 with placeholder" bash -c "curl -sk https://localhost/ | grep -q 'Coming soon'"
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

echo
echo "$P passed, $F failed"
exit "$F"
