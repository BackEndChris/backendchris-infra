#!/usr/bin/env bash
# Private qualification, server side, in one reviewed step (ADR 0007).
# Run on the server, from the root-owned checkout, after the Hetzner firewall
# web rules are narrowed to your address:
#
#   sudo -H bash /srv/infra/server/qualify-private.sh --owner-ip <IPv4> --commit <full SHA>
#
# --commit pins the reviewed version: the script stops unless /srv/infra is
# exactly at that commit and clean. It then:
#   1. checks prerequisites (root, Docker, nothing else on 80/443, files present)
#   2. renders the fictional legal pages (never the real ones)
#   3. writes caddy/.env for SITE_MODE=private with OWNER_IP (mode 600)
#   4. validates the Caddyfile and starts Caddy
#   5. waits until Caddy is running and healthy, then runs verify.sh --private
#   6. copies Caddy's local root certificate (public part only) to the
#      invoking user's home as bc-qual-root.crt, for the browser profile
# It never opens a port to anyone but OWNER_IP, never touches DNS or the
# firewall, and never prints private values. Exit code 0 only if every step and
# verify.sh passed. Safe to run again (for example after an IP change).
#
# Overrides for tests (server/tests/test_qualify_private.sh): INFRA_DIR,
# QUAL_SKIP_ROOT=1, QUAL_WAIT (seconds, default 90), QUAL_HEALTH_WAIT (default 120), QUAL_CERT_HOME.
set -uo pipefail
umask 077

INFRA_DIR="${INFRA_DIR:-/srv/infra}"
WAIT="${QUAL_WAIT:-90}"
HEALTH_WAIT="${QUAL_HEALTH_WAIT:-120}"
OWNER_IP=""
COMMIT=""

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --owner-ip) OWNER_IP="${2:-}"; shift 2 || die "--owner-ip needs a value" ;;
    --commit) COMMIT="${2:-}"; shift 2 || die "--commit needs a value" ;;
    *) die "unknown option $1" ;;
  esac
done

step "Prerequisites"
[ "${QUAL_SKIP_ROOT:-0}" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "--commit must be the full 40-character SHA"
# One public IPv4: four numbers 0-255, not 0.0.0.0, not a private/loopback range.
[[ "$OWNER_IP" =~ ^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] \
  || die "--owner-ip must be a single IPv4 address"
o1="${BASH_REMATCH[1]}"; o2="${BASH_REMATCH[2]}"; o3="${BASH_REMATCH[3]}"; o4="${BASH_REMATCH[4]}"
for o in "$o1" "$o2" "$o3" "$o4"; do [ "$((10#$o))" -le 255 ] || die "--owner-ip is not a valid IPv4 address"; done
[ "$((10#$o1))" -ne 0 ] && [ "$((10#$o1))" -ne 127 ] || die "--owner-ip must be a public address"
[ "$((10#$o1))" -ne 10 ] || die "--owner-ip must be a public address"
{ [ "$((10#$o1))" -ne 192 ] || [ "$((10#$o2))" -ne 168 ]; } || die "--owner-ip must be a public address"
{ [ "$((10#$o1))" -ne 172 ] || [ "$((10#$o2))" -lt 16 ] || [ "$((10#$o2))" -gt 31 ]; } || die "--owner-ip must be a public address"
OWNER_IP="$((10#$o1)).$((10#$o2)).$((10#$o3)).$((10#$o4))"

CADDY_DIR="$INFRA_DIR/caddy"
for f in "$INFRA_DIR/server/render-legal.sh" "$INFRA_DIR/server/verify.sh" \
         "$CADDY_DIR/compose.yml" "$CADDY_DIR/Caddyfile" "$CADDY_DIR/.env.example"; do
  [ -f "$f" ] || die "missing $f"
done
command -v docker >/dev/null || die "docker is not installed"
docker compose version >/dev/null 2>&1 || die "docker compose is not available"
have="$(git -C "$INFRA_DIR" rev-parse HEAD 2>/dev/null)" || die "$INFRA_DIR is not a git checkout"
[ "$have" = "$COMMIT" ] || die "checkout is at $have, not the approved $COMMIT"
[ -z "$(git -C "$INFRA_DIR" status --porcelain 2>/dev/null)" ] || die "checkout has local changes"
echo "checkout is exactly $COMMIT and clean"

cd "$CADDY_DIR" || die "cannot enter $CADDY_DIR"
if [ -f .env ] && grep -qE '^SITE_MODE=public' .env; then
  die ".env is in public mode; this script is for private qualification only"
fi
# Ports 80/443 must be free, unless Caddy from this compose project already holds them (re-run).
if ! docker compose ps --status running --services 2>/dev/null | grep -qx caddy; then
  listeners="$(ss -Hltnu 2>/dev/null)" || die "cannot read listening ports"
  ! grep -qE '[:.](80|443)[[:space:]]' <<<"$listeners" || die "something already listens on port 80 or 443"
fi

step "Fictional legal pages (private-test only)"
bash "$INFRA_DIR/server/render-legal.sh" --private-test || die "rendering the test pages failed"

step "Private configuration (.env, mode 600)"
[ -f .env ] || install -m 600 .env.example .env || die "cannot create .env"
chmod 600 .env
# Build the new settings in a candidate file and validate them BEFORE touching
# the live .env, so a failed validation changes nothing.
cand="$(mktemp "$CADDY_DIR/.env.candidate.XXXXXX")" || die "cannot create a candidate .env"
trap 'rm -f "$cand"' EXIT
cp .env "$cand" && chmod 600 "$cand" || die "cannot prepare the candidate .env"
set_var() { # set_var KEY VALUE: replace the active line, or append it
  if grep -qE "^$1=" "$cand"; then sed -i "s|^$1=.*|$1=$2|" "$cand"; else printf '%s=%s\n' "$1" "$2" >>"$cand"; fi
}
set_var SITE_MODE private
set_var OWNER_IP "$OWNER_IP"
grep -qx "SITE_MODE=private" "$cand" || die "candidate .env does not say SITE_MODE=private"
grep -qx "OWNER_IP=$OWNER_IP" "$cand" || die "candidate .env does not hold the given OWNER_IP"
DOMAIN="$(sed -n 's/^DOMAIN=//p' "$cand" | tail -n 1)"
[ -n "$DOMAIN" ] || die "DOMAIN is empty in .env"

step "Validate the Caddyfile with the new settings"
# Not 'docker compose run': that container would claim Caddy's fixed address on
# the web network, which the running Caddy holds ("Address already in use").
# A throwaway container with no network at all needs no address and cannot
# touch the live one; it only parses the Caddyfile with the candidate settings.
image="$(docker compose config --images 2>/dev/null | head -n 1)"
[ -n "$image" ] || die "cannot determine the Caddy image"
docker run --rm --network none --env-file "$cand" \
  -v "$CADDY_DIR/Caddyfile:/etc/caddy/Caddyfile:ro" "$image" \
  caddy validate --config /etc/caddy/Caddyfile || die "Caddyfile did not validate"
mv -f "$cand" .env || die "cannot install the new .env"
chmod 600 .env
echo "SITE_MODE=private, OWNER_IP set, DOMAIN=$DOMAIN"

step "Start (or recreate) Caddy"
docker compose up -d || die "docker compose up failed"
up=0
for _ in $(seq 1 "$WAIT"); do
  if docker compose ps --status running --services 2>/dev/null | grep -qx caddy; then up=1; break; fi
  sleep 1
done
if [ "$up" != 1 ]; then
  docker compose logs --tail 40 caddy 2>&1 | sed 's/^/  | /'
  die "Caddy did not stay running; see the log above (the startup gate prints why it refused)"
fi
# Give the startup gate and healthcheck a moment, then confirm it is still up.
sleep 5
docker compose ps --status running --services 2>/dev/null | grep -qx caddy \
  || { docker compose logs --tail 40 caddy 2>&1 | sed 's/^/  | /'; die "Caddy stopped after starting"; }
echo "Caddy is running; waiting for its health check (the first one runs after about 30 s)"
cid="$(docker compose ps -q caddy 2>/dev/null)"
health=""
for _ in $(seq 1 "$HEALTH_WAIT"); do
  health="$(docker inspect -f '{{.State.Health.Status}}' "$cid" 2>/dev/null)" || health=""
  case "$health" in healthy | unhealthy) break ;; esac
  sleep 1
done
if [ "$health" != healthy ]; then
  docker compose logs --tail 40 caddy 2>&1 | sed 's/^/  | /'
  die "Caddy is not healthy (status: ${health:-unknown})"
fi
echo "Caddy is healthy"

step "Server checks (verify.sh --private)"
rc=0
bash "$INFRA_DIR/server/verify.sh" "$DOMAIN" --private || rc=$?

step "Export Caddy's local root certificate (public part only)"
target_user="${SUDO_USER:-}"
home="${QUAL_CERT_HOME:-}"
if [ -z "$home" ] && [ -n "$target_user" ] && [ "$target_user" != root ]; then
  home="$(getent passwd "$target_user" | cut -d: -f6)"
fi
if [ -z "$home" ] || [ ! -d "$home" ]; then
  echo "No invoking user's home found; not exporting the certificate." >&2
  rc=$((rc + 1))
else
  tmp="$(mktemp "$home/.bc-qual-root.XXXXXX")" || die "cannot write in $home"
  # Only the certificate is read; the private key stays in the volume.
  if docker compose exec -T caddy cat /data/caddy/pki/authorities/local/root.crt >"$tmp" \
     && grep -q 'BEGIN CERTIFICATE' "$tmp" && ! grep -q 'PRIVATE KEY' "$tmp"; then
    chmod 644 "$tmp"
    [ -z "$target_user" ] || chown "$target_user" "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$home/bc-qual-root.crt"
    echo "Wrote $home/bc-qual-root.crt"
    echo "SHA-256 fingerprint:"
    openssl x509 -in "$home/bc-qual-root.crt" -noout -fingerprint -sha256 2>/dev/null || echo "  (openssl unavailable)"
  else
    rm -f "$tmp"
    echo "Could not export a valid root certificate." >&2
    rc=$((rc + 1))
  fi
fi

echo
if [ "$rc" = 0 ]; then
  echo "PRIVATE QUALIFICATION STEP 6/7 COMPLETE: all checks passed."
else
  echo "FINISHED WITH PROBLEMS ($rc). Do not continue; send me this output." >&2
fi
exit "$rc"
