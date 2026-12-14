#!/usr/bin/env bash
# Move the site between its stages, in one reviewed step (runbooks/GO_PUBLIC.md).
# Run on the server, from the root-owned checkout:
#
#   sudo -H bash /srv/infra/server/go-public.sh --commit <full SHA> --stage <stage> [--owner-ip <IPv4>]
#
#   placeholder  everyone: placeholder page and real legal pages, Let's Encrypt
#   preview      as placeholder, but --owner-ip gets the Portfolio
#   launch       everyone gets the Portfolio; /admin only from --owner-ip, or
#                open to the app's login with --admin-public (one of the two)
#   private      back to owner-only (needs --owner-ip)
#
# Every stage but private opens the site to the public and needs the owner's
# approval first, with DNS and the firewall already set. Nothing here changes DNS
# or the firewall. If anything fails after the switch, the previous settings and
# legal pages are restored and Caddy is restarted with them.
#
# Overrides for tests (server/tests/test_go_public.sh): INFRA_DIR, LEGAL_BASE,
# BACKUP_SPOOL, GO_SKIP_ROOT=1, GO_SERVER_IP, GO_WAIT (seconds, default 180).
set -uo pipefail
umask 077

INFRA_DIR="${INFRA_DIR:-/srv/infra}"
LEGAL_BASE="${LEGAL_BASE:-/srv/legal}"
SPOOL="${BACKUP_SPOOL:-/var/backups/backendchris}"
WAIT="${GO_WAIT:-180}"
APP=portfolio-app
PAGE_TEXT="Nothing to see here yet"
STAGE="" COMMIT="" OWNER_IP="" ADMIN_PUBLIC=0

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --stage) STAGE="${2:-}"; shift 2 || die "--stage needs a value" ;;
    --commit) COMMIT="${2:-}"; shift 2 || die "--commit needs a value" ;;
    --owner-ip) OWNER_IP="${2:-}"; shift 2 || die "--owner-ip needs a value" ;;
    --admin-public) ADMIN_PUBLIC=1; shift ;;
    *) die "unknown option $1" ;;
  esac
done

step "Prerequisites"
[ "${GO_SKIP_ROOT:-0}" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
case "$STAGE" in placeholder | preview | launch | private) ;; *) die "--stage must be placeholder, preview, launch or private" ;; esac
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "--commit must be the full 40-character SHA"
one_address() { [[ "$OWNER_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] && [ "$OWNER_IP" != 0.0.0.0 ]; }
[ "$ADMIN_PUBLIC" = 0 ] || [ "$STAGE" = launch ] || die "--admin-public has no meaning for the $STAGE stage"
case "$STAGE" in
  preview | private) one_address || die "--owner-ip must be one IPv4 address" ;;
  launch)
    if [ "$ADMIN_PUBLIC" = 1 ]; then [ -z "$OWNER_IP" ] || die "give --owner-ip or --admin-public, not both"
    else one_address || die "launch needs --owner-ip (only you reach /admin) or --admin-public"; fi ;;
  *) [ -z "$OWNER_IP" ] || die "--owner-ip has no meaning for the $STAGE stage" ;;
esac
have="$(git -C "$INFRA_DIR" rev-parse HEAD 2>/dev/null)" || die "$INFRA_DIR is not a git checkout"
[ "$have" = "$COMMIT" ] || die "checkout is at $have, not the approved $COMMIT"
[ -z "$(git -C "$INFRA_DIR" status --porcelain 2>/dev/null)" ] || die "checkout has local changes"
CADDY_DIR="$INFRA_DIR/caddy"
cd "$CADDY_DIR" || die "cannot enter $CADDY_DIR"
[ -f .env ] || die "no caddy/.env (server/SETUP.md step 10)"
DOMAIN="$(sed -n 's/^DOMAIN=//p' .env | tail -n 1)"
[ -n "$DOMAIN" ] || die "DOMAIN is empty in caddy/.env"
echo "checkout is $COMMIT; stage $STAGE for $DOMAIN"

if [ "$STAGE" != private ]; then
  step "DNS"
  ip="${GO_SERVER_IP:-$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')}"
  [ -n "$ip" ] || die "cannot determine this server's address"
  for name in "$DOMAIN" "www.$DOMAIN"; do
    # A public resolver: what visitors and Let's Encrypt will see.
    a="$(dig +short A "$name" @1.1.1.1)" || die "cannot look up $name"
    [ "$a" = "$ip" ] || die "the A record of $name is not this server"
    aaaa="$(dig +short AAAA "$name" @1.1.1.1)" || die "cannot look up $name"
    [ -z "$aaaa" ] || die "$name has an AAAA record; v1 is IPv4 only"
  done
  echo "$DOMAIN and www point here, with no AAAA record"
  [ -s "$LEGAL_BASE/identity.env" ] || die "no legal details: run server/render-legal.sh and fill in identity.env"
fi

app_answers() {
  docker exec "$APP" python -c "import urllib.request as u; u.urlopen('http://127.0.0.1:8000/ready', timeout=5)"
}
case "$STAGE" in
  preview | launch)
    step "Portfolio"
    app_answers >/dev/null 2>&1 || die "$APP is not running and ready" ;;
esac
if [ "$STAGE" = launch ]; then
  docker exec "$APP" python -c "import urllib.request as u; u.urlopen('http://127.0.0.1:8000/admin/login', timeout=5)" >/dev/null 2>&1 ||
    die "the admin login is not set up (ADMIN_SECRET_KEY and the owner's account)"
  docker exec "$APP" python -m app.release || die "the release content check failed (python -m app.release)"
  grep -qx 'result=ok' "$SPOOL/status" 2>/dev/null || die "the last backup did not succeed"
  echo "ready, release check passed, last backup ok"
fi

# ---------- everything below changes what is served; undo it on any failure ----------
keep="$(mktemp -d "$CADDY_DIR/.env.go.XXXXXX")" || die "cannot create a work folder"
CHANGED=0
restore() {
  local code=$?
  trap '' INT TERM HUP
  if [ "$code" != 0 ] && [ "$CHANGED" = 1 ]; then
    echo >&2
    echo "Restoring the previous settings and legal pages..." >&2
    cp -p "$keep/env" .env
    for f in "$keep"/pages/*/*.html; do
      [ ! -f "$f" ] || cp -p "$f" "$LEGAL_BASE/$(basename "$(dirname "$f")")/"
    done
    if docker compose up -d --force-recreate >/dev/null 2>&1; then
      echo "Restored. Check the site, and if in doubt stop serving (runbooks/PUBLIC_ROLLBACK.md)." >&2
    else
      echo "RESTORE FAILED. Stop serving now: runbooks/PUBLIC_ROLLBACK.md." >&2
    fi
  fi
  rm -rf -- "${keep:?}"
  exit "$code"
}
trap restore EXIT
trap 'exit 1' INT TERM HUP
cp -p .env "$keep/env" || die "cannot save the current .env"
for d in public private-test; do
  mkdir -p "$keep/pages/$d"
  for f in "$LEGAL_BASE/$d"/*.html; do
    [ ! -f "$f" ] || cp -p "$f" "$keep/pages/$d/" || die "cannot save the current legal pages"
  done
done

step "Legal pages"
CHANGED=1
render=("$INFRA_DIR/server/render-legal.sh")
case "$STAGE" in launch) render+=(--app) ;; private) render+=(--private-test) ;; esac
LEGAL_BASE="$LEGAL_BASE" bash "${render[@]}" || die "rendering the legal pages failed"

step "Settings"
cp .env "$keep/new" && chmod 600 "$keep/new" || die "cannot prepare the new .env"
sed -i '/^\(SITE_MODE\|FRONT\|OWNER_IP\|PUBLIC_APP\|ADMIN_ACCESS\|LEGAL_PAGES\)=/d' "$keep/new"
{
  case "$STAGE" in
    placeholder) printf 'SITE_MODE=public\nFRONT=placeholder\n' ;;
    preview) printf 'SITE_MODE=public\nFRONT=preview\nOWNER_IP=%s\n' "$OWNER_IP" ;;
    launch)
      printf 'SITE_MODE=public\nFRONT=portfolio\nPUBLIC_APP=yes\n'
      if [ "$ADMIN_PUBLIC" = 1 ]; then printf 'ADMIN_ACCESS=public\n'; else printf 'ADMIN_ACCESS=owner\nOWNER_IP=%s\n' "$OWNER_IP"; fi ;;
    private) printf 'SITE_MODE=private\nOWNER_IP=%s\n' "$OWNER_IP" ;;
  esac
} >>"$keep/new"
image="$(docker compose config --images 2>/dev/null | head -n 1)"
[ -n "$image" ] || die "cannot determine the Caddy image"
docker run --rm --network none --env-file "$keep/new" -v "$CADDY_DIR/Caddyfile:/etc/caddy/Caddyfile:ro" "$image" \
  caddy validate --config /etc/caddy/Caddyfile || die "Caddyfile did not validate"
cp "$keep/new" .env && chmod 600 .env || die "cannot install the new .env"

step "Restart Caddy"
docker compose up -d --force-recreate || die "docker compose up failed"
health=""
for _ in $(seq 1 "$WAIT"); do
  health="$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q caddy 2>/dev/null)" 2>/dev/null)" || health=""
  [ "$health" = healthy ] && break
  sleep 1
done
if [ "$health" != healthy ]; then
  docker compose logs --tail 40 caddy 2>&1 | sed 's/^/  | /'
  die "Caddy is not healthy"
fi

if [ "$STAGE" = private ]; then
  step "Server checks"
  bash "$INFRA_DIR/server/verify.sh" "$DOMAIN" --private || die "verify.sh --private failed"
else
  step "Trusted certificates (up to $WAIT s)"
  # From this server, with the system's trust store: an untrusted certificate fails.
  get() { local host="$1" path="$2"; shift 2; curl -s --max-time 10 --resolve "$host:443:127.0.0.1" "$@" "https://$host$path"; }
  for name in "$DOMAIN" "www.$DOMAIN"; do
    ok=0
    for _ in $(seq 1 "$WAIT"); do
      if get "$name" / -o /dev/null; then ok=1; break; fi
      sleep 1
    done
    if [ "$ok" != 1 ]; then
      docker compose logs --tail 40 caddy 2>&1 | sed 's/^/  | /'
      die "no trusted certificate for $name (is the firewall open for 80 and 443?)"
    fi
    echo "trusted certificate for $name"
  done

  step "What a visitor gets"
  for p in / /impressum /datenschutz; do
    [ "$(get "$DOMAIN" "$p" -o /dev/null -w '%{http_code}')" = 200 ] || die "$p does not answer 200"
  done
  front="$(get "$DOMAIN" /)" || die "cannot read the front page"
  if [ "$STAGE" = launch ]; then
    ! grep -q "$PAGE_TEXT" <<<"$front" || die "the placeholder is still served"
    [ "$(get "$DOMAIN" /ready -o /dev/null -w '%{http_code}')" = 200 ] || die "/ready does not answer 200"
    # This request does not come from the owner's address.
    [ "$ADMIN_PUBLIC" = 1 ] || [ "$(get "$DOMAIN" /admin/login -o /dev/null -w '%{http_code}')" = 404 ] ||
      die "/admin is reachable from another address"
  else
    grep -q "$PAGE_TEXT" <<<"$front" || die "visitors do not get the placeholder"
  fi

  step "Server checks"
  bash "$INFRA_DIR/server/verify.sh" "$DOMAIN" || die "verify.sh failed"
fi

# The name is public from here on; verify.sh --private then expects the DNS records.
[ "$STAGE" = private ] || : >"$LEGAL_BASE/published" || die "cannot record that the site has been public"
CHANGED=0
echo
echo "STAGE $STAGE COMPLETE: all checks passed."
[ "$STAGE" = private ] || echo "Now check from outside (runbooks/GO_PUBLIC.md): this server cannot see what the internet sees."
