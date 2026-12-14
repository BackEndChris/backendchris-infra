#!/usr/bin/env bash
# Build the Impressum and Datenschutzerklärung from the templates in legal/ and
# the private details in /srv/legal/identity.env. Run on the server:
#
#   sudo -H bash /srv/infra/server/render-legal.sh
#
# The first run creates identity.env from the example; fill it in and run again.
# For private qualification no details are needed:
#
#   sudo -H bash /srv/infra/server/render-legal.sh --private-test
#
# writes pages with fictional values marked PRIVATE-TEST to a separate folder,
# /srv/legal/private-test. Public mode never reads that folder, and the real
# pages are left as they are.
#
# The privacy notice has two versions. Without options it describes the
# placeholder site; --app describes the Portfolio with its request log and admin
# login, and is required before the app is public. Both options may be combined.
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
TEST=0 DROP=APP KEEP=NOAPP
for arg in "$@"; do
  case "$arg" in
    --private-test) TEST=1 ;;
    --app) DROP=NOAPP KEEP=APP ;;
    *) die "unknown option $arg" ;;
  esac
done

OUT="$BASE/public"
[ "$TEST" = 0 ] || OUT="$BASE/private-test"
mkdir -p "$BASE/public" "$BASE/private-test"
chmod 700 "$BASE" "$BASE/public" "$BASE/private-test"
if [ "$TEST" = 0 ] && [ ! -e "$IDENTITY" ]; then
  cp "$TEMPLATES/identity.env.example" "$IDENTITY"
  chmod 600 "$IDENTITY"
  echo "Created $IDENTITY. Fill it in (sudo nano $IDENTITY), then run this again."
  exit 2
fi
[ "$TEST" = 1 ] || chmod 600 "$IDENTITY"

# Read the values as data; the file is never executed.
declare -A value
for key in "${KEYS[@]}"; do
  if [ "$TEST" = 1 ]; then
    v="PRIVATE-TEST $key (fictional)"
  else
    v="$(sed -n "s/^$key=//p" "$IDENTITY" | tail -n 1 | tr -d '\r')"
  fi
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
  # Drop the other version's blocks, then the marker lines of the one kept.
  html="$(tr -d '\r' <"$TEMPLATES/$page.html.template" |
    sed -e "/^<!--$DROP-->$/,/^<!--\/$DROP-->$/d" -e "/^<!--\/\{0,1\}$KEEP-->$/d")"
  for key in "${KEYS[@]}"; do
    html="${html//"{{$key}}"/${value[$key]}}"
  done
  [[ "$html" != *'{{'* ]] || die "$page: unfilled placeholder"
  printf '%s\n' "$html" >"$work/$page.html"
  chmod 600 "$work/$page.html"
done
for page in "${PAGES[@]}"; do mv "$work/$page.html" "$OUT/$page.html"; done
echo "Wrote ${PAGES[*]} to $OUT. Check them in a browser once Caddy serves them."
