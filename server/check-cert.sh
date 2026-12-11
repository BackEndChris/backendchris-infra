#!/usr/bin/env bash
# Check the public certificates of a domain and its www name. Run from any
# machine with bash, openssl and GNU date (Git Bash on Windows is fine):
#
#   bash server/check-cert.sh backendchris.dev
#
# FAILs if there is no connection, the certificate is not trusted or is for
# another name, or less than a quarter of its lifetime is left. Caddy renews
# when a third is left, so a FAIL means renewal has been failing for a while.
# The exit code is the number of failures.
#
# Options (for tests): --cafile <pem>  --connect <host:port>  --min-left <percent>
set -u

DOMAIN="" CAFILE="" CONNECT="" MIN_LEFT=25
while [ $# -gt 0 ]; do
  case "$1" in
    --cafile) CAFILE="${2:-}"; shift 2 ;;
    --connect) CONNECT="${2:-}"; shift 2 ;;
    --min-left) MIN_LEFT="${2:-}"; shift 2 ;;
    -*) echo "unknown option $1" >&2; exit 64 ;;
    *) DOMAIN="$1"; shift ;;
  esac
done
if [ -z "$DOMAIN" ] || ! [[ "$MIN_LEFT" =~ ^[0-9]+$ ]]; then
  echo "Usage: bash check-cert.sh <domain>" >&2
  exit 64
fi

FAILS=0
fail() { printf 'FAIL  %s\n' "$1"; FAILS=$((FAILS + 1)); }

check_name() {
  local name="$1" out start end s e now left life
  out="$(timeout 20 openssl s_client -connect "${CONNECT:-$name:443}" -servername "$name" \
    -verify_hostname "$name" -verify_return_error ${CAFILE:+-CAfile "$CAFILE"} </dev/null 2>/dev/null)" ||
    { fail "$name: no connection, or no trusted certificate for this name"; return; }
  start="$(openssl x509 -noout -startdate <<<"$out" 2>/dev/null)" || { fail "$name: no certificate"; return; }
  end="$(openssl x509 -noout -enddate <<<"$out" 2>/dev/null)" || { fail "$name: no certificate"; return; }
  s="$(date -u -d "${start#*=}" +%s)" && e="$(date -u -d "${end#*=}" +%s)" && now="$(date -u +%s)" ||
    { fail "$name: could not read the dates"; return; }
  life=$((e - s)) left=$((e - now))
  if [ "$life" -le 0 ] || [ $((left * 100)) -lt $((life * MIN_LEFT)) ]; then
    fail "$name: expires ${end#*=}, under $MIN_LEFT% of its lifetime left"
  else
    printf 'PASS  %s: expires %s (%d days, %d%% of its lifetime left)\n' \
      "$name" "${end#*=}" $((left / 86400)) $((left * 100 / life))
  fi
}

check_name "$DOMAIN"
check_name "www.$DOMAIN"
exit "$FAILS"
