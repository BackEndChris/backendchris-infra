#!/usr/bin/env bash
# Checks that the server matches server/SETUP.md.
# Usage (on the server): sudo bash /srv/infra/server/verify.sh backendchris.dev
# Every line should print PASS. Exit code is the number of failures.

set -u

DOMAIN="${1:-}"
FAILS=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }
check() {
  # check "<description>" <command...>
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then pass "$desc"; else fail "$desc"; fi
}

if [ "$(id -u)" -ne 0 ]; then
  echo "Run with sudo." >&2
  exit 1
fi
if [ -z "$DOMAIN" ]; then
  echo "Usage: sudo bash verify.sh <domain>" >&2
  exit 1
fi

echo "== SSH"
SSHD="$(sshd -T 2>/dev/null)"
check "root login disabled"           grep -qx 'permitrootlogin no' <<<"$SSHD"
check "password login disabled"       grep -qx 'passwordauthentication no' <<<"$SSHD"
check "keyboard-interactive disabled" grep -qx 'kbdinteractiveauthentication no' <<<"$SSHD"

echo "== Updates and time"
check "unattended-upgrades enabled"   systemctl is-enabled unattended-upgrades
check "timezone is UTC"               bash -c '[ "$(timedatectl show -p Timezone --value)" = "Etc/UTC" ] || [ "$(timedatectl show -p Timezone --value)" = "UTC" ]'

echo "== Docker"
check "docker running"                systemctl is-active docker
check "log rotation configured"       grep -q '"max-size"' /etc/docker/daemon.json
check "shared 'web' network exists"   docker network inspect web
check "caddy_data volume exists"      docker volume inspect caddy_data
check "caddy container healthy"       bash -c '[ "$(docker inspect -f "{{.State.Health.Status}}" caddy-caddy-1)" = "healthy" ]'

echo "== Secrets"
ENV_FILE=/srv/infra/caddy/.env
check "caddy/.env exists"             test -f "$ENV_FILE"
check "caddy/.env is mode 600"        bash -c "[ \"\$(stat -c %a $ENV_FILE)\" = 600 ]"
check "no .env tracked by git"        bash -c 'cd /srv/infra && [ -z "$(git ls-files | grep -E "(^|/)\.env$")" ]'

echo "== Open ports (public listeners should be 22, 80, 443 only)"
UNEXPECTED="$(ss -Hltnu | awk '{print $5}' \
  | grep -Ev '^(127\.|\[::1\]|\[::ffff:127\.)' \
  | grep -Ev ':(22|80|443)$' \
  | grep -Ev ':(68|546)$' \
  || true)"
# 127.x and ::1 are local-only (for example the DNS resolver on 127.0.0.53).
# 68 and 546 are the DHCP client the server uses to get its own address.
if [ -z "$UNEXPECTED" ]; then pass "no unexpected listening ports"; else fail "unexpected listening ports: $(echo "$UNEXPECTED" | tr '\n' ' ')"; fi

echo "== HTTPS"
check "https://$DOMAIN answers 200"           bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' https://$DOMAIN)\" = 200 ]"
check "http redirects to https"               bash -c "curl -sI http://$DOMAIN | grep -qi '^location: https://$DOMAIN'"
check "www redirects to main domain"          bash -c "curl -sI https://www.$DOMAIN | grep -qi '^location: https://$DOMAIN'"
check "HSTS header present"                   bash -c "curl -sI https://$DOMAIN | grep -qi '^strict-transport-security'"

echo
if [ "$FAILS" -eq 0 ]; then echo "All checks passed."; else echo "$FAILS check(s) failed."; fi
exit "$FAILS"
