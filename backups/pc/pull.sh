#!/usr/bin/env bash
# Fetch every backup the PC does not have yet from the server (docs/phase-1.md, P1-C). Git Bash.
#
#   bash pull.sh [config file]       default: ~/bc-backups/pull.conf
#
# Config lines: HOST=<server address>   KEY=<private key file for backup-pull>   DEST=<folder, optional>
#
# A file is only put in place after its checksum matches, an existing copy is never overwritten, and
# nothing is deleted because the server deleted it. Old copies are pruned only after a run without
# errors (7 daily and 4 weekly are kept). Exit codes: 0 fine. 1 a transfer or integrity error.
# 2 copies are fine but the server reports a failed backup or the newest copy is over 26 hours old.
#
# Tests replace the SSH transport with BK_TRANSPORT=<command>, and BK_MAX_AGE (seconds).
set -uo pipefail
umask 077
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$HERE/lib.sh" ]; then . "$HERE/lib.sh"; else . "$HERE/../lib.sh"; fi

CONF="${1:-$HOME/bc-backups/pull.conf}"
[ -f "$CONF" ] || { echo "FAIL  no config file $CONF" >&2; exit 1; }
conf() { sed -n "s/^$1=//p" "$CONF" | head -n 1 | tr -d '\r'; }
HOST="$(conf HOST)"
KEY="$(conf KEY)"
DEST="$(conf DEST)"
DEST="${DEST:-$HOME/bc-backups/archives}"
MAX_AGE="${BK_MAX_AGE:-93600}"

remote() {
  if [ -n "${BK_TRANSPORT:-}" ]; then $BK_TRANSPORT "$@"; return; fi
  ssh -n -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none -o ForwardAgent=no \
    -o ConnectTimeout=20 -i "$KEY" "backup-pull@$HOST" "$*"
}
errors=0
bad() { echo "FAIL  $*"; errors=$((errors + 1)); }

mkdir -p "$DEST" || { echo "FAIL  cannot create $DEST" >&2; exit 1; }
# One run at a time; a lock older than an hour is from a run that died.
LOCK="$DEST/.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  if [ -n "$(find "$LOCK" -maxdepth 0 -mmin +60 2>/dev/null)" ] && rmdir "$LOCK" && mkdir "$LOCK" 2>/dev/null; then :
  else echo "another pull is running"; exit 0; fi
fi
PART="$DEST/.part.$$"
trap 'rm -f -- "${PART:?}" "${PART:?}.sha256"; rmdir "$LOCK" 2>/dev/null' EXIT
trap 'exit 1' INT TERM

echo "pull $(date -u +%FT%TZ)"
list="$(remote list | tr -d '\r')" || { echo "FAIL  cannot list the server's backups"; exit 1; }
new=0 same=0
for name in $list; do
  [[ "$name" =~ $NAME_RE ]] || { bad "unexpected name from the server, ignored"; continue; }
  if ! remote get "$name.sha256" >"$PART.sha256"; then bad "$name: cannot fetch the checksum"; continue; fi
  want="$(awk -v n="$name" 'NR==1 && $2==n {print $1}' "$PART.sha256")"
  [[ "$want" =~ ^[0-9a-f]{64}$ ]] || { bad "$name: the checksum file is not valid"; continue; }
  if [ -e "$DEST/$name" ]; then
    # Already here: keep ours. A different checksum on the server is an alarm, not a reason to replace.
    if [ "$(sha256sum <"$DEST/$name" | cut -d' ' -f1)" = "$want" ]; then
      same=$((same + 1))
      [ -e "$DEST/$name.sha256" ] || cp "$PART.sha256" "$DEST/$name.sha256"
    else
      bad "$name: the copy here differs from the server's checksum; the local copy was kept"
    fi
    continue
  fi
  if ! remote get "$name" >"$PART"; then bad "$name: transfer failed"; continue; fi
  if [ "$(sha256sum <"$PART" | cut -d' ' -f1)" != "$want" ]; then bad "$name: checksum mismatch (incomplete or altered); discarded"; continue; fi
  mv "$PART.sha256" "$DEST/$name.sha256" && mv "$PART" "$DEST/$name" || { bad "$name: cannot store"; continue; }
  new=$((new + 1))
  echo "stored $name"
done
echo "$new new, $same already here"

status="$(remote status | tr -d '\r')" || status=""
server_ok=1
grep -qx 'result=ok' <<<"$status" || { server_ok=0; echo "ALARM  the server's last backup did not succeed: $(sed -n 's/^reason=//p' <<<"$status")"; }

if [ "$errors" = 0 ]; then
  for old in $(cd "$DEST" && ls | retention_drop 7 4); do
    rm -f -- "${DEST:?}/${old:?}" "${DEST:?}/${old:?}.sha256"
    echo "pruned $old"
  done
fi

newest="$(cd "$DEST" && ls | grep -E "$NAME_RE" | LC_ALL=C sort | tail -n 1)"
fresh=0
if [ -n "$newest" ]; then
  age="$(name_age "$newest")" && [ "$age" -le "$MAX_AGE" ] && fresh=1
  echo "newest copy: $newest"
fi
[ "$fresh" = 1 ] || echo "ALARM  no backup copy from the last $((MAX_AGE / 3600)) hours"

[ "$errors" = 0 ] || exit 1
[ "$server_ok" = 1 ] && [ "$fresh" = 1 ] || exit 2
echo "OK"
