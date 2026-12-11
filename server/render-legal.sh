#!/usr/bin/env bash
# Build the Impressum and Datenschutzerklärung from the templates in legal/ and
# the private details in /srv/legal/identity.env. Run on the server:
#
#   sudo -H bash /srv/infra/server/render-legal.sh
#
# The first run creates identity.env from the example; fill it in and run again.
# Personal details never enter Git. This script never prints them.
# LEGAL_BASE (default /srv/legal) is for tests.
set -euo pipefail
shopt -u patsub_replacement 2>/dev/null || true # keep "&" in values literal
umask 077

SELF_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
TEMPLATES="$SELF_DIR/../legal"
BASE="${LEGAL_BASE:-/srv/legal}"
IDENTITY="$BASE/identity.env"
KEYS=(NAME STREET POSTCODE_CITY COUNTRY EMAIL MAIL_PROVIDER AUTHORITY_NAME AUTHORITY_ADDRESS)
PAGES=(impressum datenschutz)

die() { echo "STOP: $*" >&2; exit 1; }

mkdir -p "$BASE/public"
chmod 700 "$BASE" "$BASE/public"
if [ ! -e "$IDENTITY" ]; then
  cp "$TEMPLATES/identity.env.example" "$IDENTITY"
  chmod 600 "$IDENTITY"
  echo "Created $IDENTITY. Fill it in (sudo nano $IDENTITY), then run this again."
  exit 2
fi
chmod 600 "$IDENTITY"

# Read the values as data; the file is never executed.
declare -A value
for key in "${KEYS[@]}"; do
  v="$(sed -n "s/^$key=//p" "$IDENTITY" | tail -n 1 | tr -d '\r')"
  v="${v#\"}"
  v="${v%\"}"
  [[ "$v" =~ [^[:space:]] ]] || die "$key is empty in $IDENTITY"
  [[ "$v" != *'{{'* ]] || die "$key contains '{{'"
  v="${v//&/&amp;}"
  v="${v//</&lt;}"
  v="${v//>/&gt;}"
  value[$key]="${v//\"/&quot;}"
done

# Build everything first, then replace: a failure leaves the old pages as they were.
work="$(mktemp -d "$BASE/.render.XXXXXX")"
trap 'rm -rf "$work"' EXIT
for page in "${PAGES[@]}"; do
  html="$(cat "$TEMPLATES/$page.html.template")"
  for key in "${KEYS[@]}"; do
    html="${html//"{{$key}}"/${value[$key]}}"
  done
  [[ "$html" != *'{{'* ]] || die "$page: unfilled placeholder"
  printf '%s\n' "$html" >"$work/$page.html"
  chmod 600 "$work/$page.html"
done
for page in "${PAGES[@]}"; do mv "$work/$page.html" "$BASE/public/$page.html"; done
echo "Wrote ${PAGES[*]} to $BASE/public. Check them in a browser once Caddy serves them."
