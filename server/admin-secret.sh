#!/usr/bin/env bash
# Give the Portfolio its ADMIN_SECRET_KEY, once. Run on the server:
#
#   sudo -H bash /srv/infra/server/admin-secret.sh
#
# Generates the key into /srv/portfolio/.env (mode 600) without printing it. An
# existing key is never replaced: changing it invalidates the authenticator app.
# The key is in every encrypted backup, with the rest of that file. The app reads
# it when its container is next created (scripts/deploy.sh).
# PORTFOLIO_DIR and SECRET_SKIP_ROOT are for tests.
set -euo pipefail
umask 077
die() { echo "STOP: $*" >&2; exit 1; }
[ "${SECRET_SKIP_ROOT:-0}" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
env="${PORTFOLIO_DIR:-/srv/portfolio}/.env"
[ -f "$env" ] || die "no $env (the Portfolio is not provisioned)"
chmod 600 "$env"
if grep -qE '^ADMIN_SECRET_KEY=.{32,}' "$env"; then
  echo "ADMIN_SECRET_KEY is already set; left as it is."
  exit 0
fi
! grep -qE '^ADMIN_SECRET_KEY=.+' "$env" || die "ADMIN_SECRET_KEY is shorter than 32 characters; fix it by hand"
key="$(openssl rand -hex 32)"
[ "${#key}" = 64 ] || die "could not generate a key"
tmp="$(mktemp "$env.XXXXXX")"
trap 'rm -f -- "$tmp"' EXIT
{ grep -vE '^ADMIN_SECRET_KEY=' "$env" || true; printf 'ADMIN_SECRET_KEY=%s\n' "$key"; } >"$tmp"
chmod 600 "$tmp"
mv -f "$tmp" "$env"
echo "ADMIN_SECRET_KEY added to $env (not shown)."
