#!/usr/bin/env bash
# Nightly encrypted backup (docs/phase-1.md, P1-C). Run as root, normally by backchris-backup.timer.
#
# Makes one archive bc-backup-<UTC>.tar.age (+ .sha256) in the spool, encrypted to the public keys in
# the recipients file. The server cannot decrypt it. Plaintext exists only under /run (memory) and is
# removed on every exit. An archive appears in the spool only when complete, and older ones are pruned
# only after a new one has been published: a failed run never touches the last good backup.
#
# Exit code 0 only if a new archive was published. The result is also written to <spool>/status.
#
# Overrides for tests: BK_INFRA_DIR, BK_PORTFOLIO_DIR, BK_LEGAL_DIR, BK_SPOOL, BK_WORK, BK_RECIPIENTS,
# BK_DB, BK_APP, BK_CADDY, BK_VOLUME, BK_MEDIA_VOLUME, BK_GROUP, BK_MIN_FREE_MB, BK_LOCK_WAIT, BK_KEEP_DAYS.
set -uo pipefail
umask 077

HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/../lib.sh"
INFRA_DIR="${BK_INFRA_DIR:-/srv/infra}"
PDIR="${BK_PORTFOLIO_DIR:-/srv/portfolio}"
LEGAL_DIR_="${BK_LEGAL_DIR:-/srv/legal}"
SPOOL="${BK_SPOOL:-/var/backups/backendchris}"
WORK="${BK_WORK:-/run/backchris-backup}"
RECIPIENTS="${BK_RECIPIENTS:-/etc/backchris-backup/recipients}"
DB="${BK_DB:-portfolio-portfolio-db-1}"
APP="${BK_APP:-portfolio-app}"
CADDY="${BK_CADDY:-caddy-caddy-1}"
VOLUME="${BK_VOLUME:-caddy_data}"
MEDIA_VOLUME="${BK_MEDIA_VOLUME:-portfolio_media}"
GROUP="${BK_GROUP:-backup-pull}"
MIN_FREE_MB="${BK_MIN_FREE_MB:-2048}"
WARN_BYTES=$((500 * 1024 * 1024))
LOCK_WAIT="${BK_LOCK_WAIT:-600}"
KEEP_DAYS="${BK_KEEP_DAYS:-7}"

REASON="interrupted"
OUT=""
HELD_PORTFOLIO_LOCK=0
STARTED="$(date -u +%FT%TZ)"

die() { REASON="$*"; echo "BACKUP FAILED: $*" >&2; exit 1; }

write_status() { # <ok|failed> <reason or archive name>
  local last_ok="" last_name=""
  if [ -f "$SPOOL/status" ]; then
    last_ok="$(sed -n 's/^last_success=//p' "$SPOOL/status")"
    last_name="$(sed -n 's/^last_archive=//p' "$SPOOL/status")"
  fi
  if [ "$1" = ok ]; then last_ok="$STARTED"; last_name="$2"; fi
  {
    echo "last_run=$STARTED"
    echo "result=$1"
    [ "$1" = ok ] || echo "reason=$2"
    echo "last_success=$last_ok"
    echo "last_archive=$last_name"
  } >"$SPOOL/.status.tmp" && chgrp "$GROUP" "$SPOOL/.status.tmp" && chmod 640 "$SPOOL/.status.tmp" &&
    mv -f "$SPOOL/.status.tmp" "$SPOOL/status"
}

finish() {
  local code=$?
  trap '' INT TERM HUP
  [ -z "${PG_PID:-}" ] || kill "$PG_PID" 2>/dev/null
  rm -rf -- "${WORK:?}"
  if [ -n "$OUT" ]; then rm -f -- "${SPOOL:?}/.${OUT:?}.tmp" "${SPOOL:?}/.${OUT:?}.sha256.tmp"; fi
  if [ "$HELD_PORTFOLIO_LOCK" = 1 ]; then
    rm -f -- "${PDIR:?}/state/lock/backup-owner"
    rmdir "$PDIR/state/lock" 2>/dev/null
  fi
  if [ "$code" != 0 ]; then write_status failed "$REASON"; fi
  exit "$code"
}

[ -d "$SPOOL" ] || { echo "BACKUP FAILED: no spool folder $SPOOL (run backups/server/install.sh)" >&2; exit 1; }
exec 9>"$SPOOL/.runlock" || { echo "BACKUP FAILED: cannot open the run lock" >&2; exit 1; }
# Another backup is running: it reports its own result, so leave the status alone.
flock -n 9 || { echo "another backup is running" >&2; exit 1; }
trap finish EXIT
trap 'exit 1' INT TERM HUP

# ---------- prerequisites ----------
command -v age >/dev/null 2>&1 || die "age is not installed"
[ -s "$RECIPIENTS" ] || die "no recipients file"
[ "$(grep -cE '^age1[0-9a-z]{58}$' "$RECIPIENTS")" = 2 ] && [ "$(grep -c . "$RECIPIENTS")" = 2 ] &&
  [ "$(sort -u "$RECIPIENTS" | grep -c .)" = 2 ] || die "the recipients file must hold exactly two different age public keys"
free="$(df -Pm "$SPOOL" | awk 'NR==2 {print $4}')"
[[ "$free" =~ ^[0-9]+$ ]] && [ "$free" -ge "$MIN_FREE_MB" ] || die "less than $MIN_FREE_MB MB free for the spool"
[ "$(docker inspect -f '{{.State.Running}}' "$DB" 2>/dev/null)" = true ] || die "the database container is not running"
for f in "$PDIR/.env" "$PDIR/state/current" "$INFRA_DIR/caddy/.env"; do [ -s "$f" ] || die "missing $f"; done

# ---------- no deploy or restore may run meanwhile (deploy.sh uses the same directory as its lock) ----------
waited=0
until mkdir "$PDIR/state/lock" 2>/dev/null; do
  # Our own marker while we hold the run lock means an earlier backup was killed: clear it.
  if [ -f "$PDIR/state/lock/backup-owner" ]; then
    rm -f -- "${PDIR:?}/state/lock/backup-owner"; rmdir "$PDIR/state/lock" 2>/dev/null && continue
  fi
  [ "$waited" -lt "$LOCK_WAIT" ] || die "a deployment holds $PDIR/state/lock"
  sleep 5; waited=$((waited + 5))
done
HELD_PORTFOLIO_LOCK=1
echo "backup $STARTED" >"$PDIR/state/lock/backup-owner" || die "cannot mark the lock"

rm -rf -- "${WORK:?}"
mkdir -p "$WORK/archive/files" || die "cannot create the work folder"
A="$WORK/archive"

# ---------- database: dump and fingerprint from one snapshot ----------
coproc PG { docker exec -i "$DB" psql -U postgres -d portfolio_db -qAt -v ON_ERROR_STOP=1 2>"$WORK/psql.err"; }
pg_ask() { # <sql>: prints the result lines; fails if the session is gone
  local line
  printf '%s\n\\echo __END__\n' "$1" >&"${PG[1]}" || return 1
  while IFS= read -r -t 120 line <&"${PG[0]}"; do
    [ "$line" = __END__ ] && return 0
    printf '%s\n' "$line"
  done
  return 1
}
snapshot="$(pg_ask "$FP_SETTINGS BEGIN ISOLATION LEVEL REPEATABLE READ; SELECT pg_export_snapshot();")" || die "cannot start the database snapshot"
[[ "$snapshot" =~ ^[0-9A-F]+-[0-9A-F]+-[0-9]+$ ]] || die "unexpected snapshot id"
docker exec "$DB" pg_dump -U postgres -Fc --snapshot="$snapshot" --exclude-table-data="$NO_DATA_TABLE" portfolio_db >"$A/files/portfolio_db.dump" || die "pg_dump failed"
tables="$(pg_ask "$FP_TABLES")" || die "cannot list the tables"
[ -n "$tables" ] || die "the database has no tables"
: >"$A/FINGERPRINT"
while IFS= read -r t; do
  line="$(pg_ask "$(fp_query "$t")")" || die "cannot fingerprint a table"
  [[ "$line" =~ \|[0-9]+\|[0-9a-f]{32}$ ]] || die "unexpected fingerprint line"
  echo "$line" >>"$A/FINGERPRINT"
done <<<"$tables"
refs=""
slots="$(pg_ask "$HAS_SLOTS")" || die "cannot look for the content table"
[ "$slots" != t ] || refs="$(pg_ask "$MEDIA_REFS")" || die "cannot list the pictures the site uses"
pg_ask "COMMIT;" >/dev/null || die "cannot end the snapshot"
docker exec -i "$DB" pg_restore --list <"$A/files/portfolio_db.dump" >"$WORK/dump.list" 2>&1 || die "the dump is not a readable archive"

# ---------- configuration, release state, certificates ----------
cp -p -- "$PDIR/.env" "$A/files/portfolio.env" || die "cannot copy the portfolio .env"
cp -p -- "$INFRA_DIR/caddy/.env" "$A/files/caddy.env" || die "cannot copy the caddy .env"
mkdir "$A/files/state" || die "cannot create the state copy"
for f in current previous release.env history.log; do
  [ ! -f "$PDIR/state/$f" ] || cp -p -- "$PDIR/state/$f" "$A/files/state/$f" || die "cannot copy the release state"
done
[ ! -f "$LEGAL_DIR_/identity.env" ] || cp -p -- "$LEGAL_DIR_/identity.env" "$A/files/identity.env" || die "cannot copy identity.env"
certs="$(docker volume inspect -f '{{.Mountpoint}}' "$VOLUME" 2>/dev/null)" && [ -d "$certs" ] || die "cannot find the $VOLUME volume"
tar -C "$certs" -cf "$A/files/caddy_data.tar" . || die "cannot archive the certificate storage"
tar -tf "$A/files/caddy_data.tar" >/dev/null || die "the certificate archive is not readable"

current="$(tr -d '\r\n' <"$PDIR/state/current")"

# ---------- uploaded files ----------
# Taken after the database dump: a file is stored before the row that names it.
# Without the volume there is nothing to save, unless the released app declares it.
media=""
if media="$(docker volume inspect -f '{{.Mountpoint}}' "$MEDIA_VOLUME" 2>/dev/null)" && [ -n "$media" ]; then
  [ -d "$media" ] || die "cannot read the $MEDIA_VOLUME volume"
  # Unfinished uploads (*.tmp) are left out. The hashes are taken from the archive itself, so they
  # cannot disagree with it if a picture is replaced meanwhile.
  tar -C "$media" --exclude='*.tmp' -cf "$A/files/media.tar" . || die "cannot archive the uploaded files"
  mkdir "$WORK/media" && tar -C "$WORK/media" -xf "$A/files/media.tar" || die "the upload archive is not readable"
  (cd "$WORK/media" && find . -type f -print0 | sort -z | xargs -0r sha256sum) >"$A/files/media.sha256" || die "cannot hash the uploaded files"
else
  released="$(git -c safe.directory="$PDIR" -C "$PDIR" show "$current:compose.yml" 2>/dev/null)"
  ! grep -q "$MEDIA_VOLUME" <<<"$released" || die "the released app uses $MEDIA_VOLUME, but the volume is not there"
fi

# The dump and the files must belong together: replacing a picture deletes the old file.
while IFS= read -r ref; do
  [ -z "$ref" ] || [ -f "$WORK/media/${ref#/media/}" ] || die "a picture the database names is missing (replaced during the backup?)"
done <<<"$refs"

# ---------- manifest: exact identifiers for a rebuild ----------
previous="$(cat "$PDIR/state/previous" 2>/dev/null | tr -d '\r\n')"
[[ "$current" =~ ^[0-9a-f]{40}$ ]] || die "state/current is not a commit SHA"
image_ref() { docker inspect -f '{{.Config.Image}}' "$1" 2>/dev/null; }
image_id_of() { docker inspect -f '{{.Image}}' "$1" 2>/dev/null; }
app_image_id() { docker image inspect -f '{{.Id}}' "ghcr.io/backendchris/backendchris-portfolio:$1" 2>/dev/null; }
{
  echo "format=1"
  echo "created=$STARTED"
  echo "infra_commit=$(git -c safe.directory="$INFRA_DIR" -C "$INFRA_DIR" rev-parse HEAD)"
  echo "portfolio_current=$current"
  echo "portfolio_previous=$previous"
  if [ -f "$A/files/media.tar" ]; then echo "media_files=$(grep -c . "$A/files/media.sha256")"; else echo "media_files=no-volume"; fi
  echo "app_image=$(image_ref "$APP")"
  echo "app_image_id=$(image_id_of "$APP")"
  [ -z "$previous" ] || echo "app_previous_image_id=$(app_image_id "$previous")"
  echo "db_image=$(image_ref "$DB")"
  echo "db_image_id=$(image_id_of "$DB")"
  echo "caddy_image=$(image_ref "$CADDY")"
  echo "caddy_image_id=$(image_id_of "$CADDY")"
  # The digest-pinned base images the app was built from, as written in the released Dockerfile.
  git -c safe.directory="$PDIR" -C "$PDIR" show "$current:Dockerfile" 2>/dev/null |
    grep -oE '[A-Za-z0-9./_-]+:[A-Za-z0-9._-]+@sha256:[0-9a-f]{64}' | sort -u | sed 's/^/app_base_image=/'
  root="$certs/caddy/pki/authorities/local/root.crt"
  [ ! -f "$root" ] || echo "caddy_root_sha256=$(openssl x509 -in "$root" -noout -fingerprint -sha256 | cut -d= -f2)"
} >"$A/MANIFEST" || die "cannot write the manifest"
for key in infra_commit app_image_id db_image caddy_image app_base_image; do
  grep -qE "^$key=.+" "$A/MANIFEST" || die "the manifest lacks $key"
done
(cd "$A/files" && find . -type f -print0 | sort -z | xargs -0 sha256sum) >"$A/SHA256SUMS" || die "cannot hash the files"

# ---------- encrypt, check, publish ----------
# A published archive is never replaced: two runs within one second wait for the next one.
name="bc-backup-$(date -u +%Y%m%dT%H%M%SZ).tar.age"
for _ in 1 2 3; do
  [ -e "$SPOOL/$name" ] || break
  sleep 1; name="bc-backup-$(date -u +%Y%m%dT%H%M%SZ).tar.age"
done
[ ! -e "$SPOOL/$name" ] || die "an archive with this name already exists"
OUT="$name"
tar -C "$A" -cf - . | age -R "$RECIPIENTS" -o "$SPOOL/.$OUT.tmp" || die "encryption failed"
[ "$(head -n 1 "$SPOOL/.$OUT.tmp")" = "age-encryption.org/v1" ] || die "the output is not an age file"
[ "$(sed '/^--- /q' "$SPOOL/.$OUT.tmp" | grep -ac '^-> X25519 ')" = 2 ] || die "the archive is not encrypted to both keys"
(cd "$SPOOL" && sha256sum ".$OUT.tmp" | awk -v n="$OUT" '{print $1"  "n}' >".$OUT.sha256.tmp") || die "cannot write the checksum"
chgrp "$GROUP" "$SPOOL/.$OUT.tmp" "$SPOOL/.$OUT.sha256.tmp" && chmod 640 "$SPOOL/.$OUT.tmp" "$SPOOL/.$OUT.sha256.tmp" || die "cannot set permissions"
# The checksum first: an archive is listed only when both exist.
mv "$SPOOL/.$OUT.sha256.tmp" "$SPOOL/$OUT.sha256" && mv "$SPOOL/.$OUT.tmp" "$SPOOL/$OUT" || die "cannot publish the archive"
bytes="$(stat -c %s "$SPOOL/$OUT")"
write_status ok "$OUT" || die "published $OUT but cannot write the status"
echo "published $OUT ($bytes bytes, $(grep -c . "$A/FINGERPRINT") tables)"
[ "$bytes" -le "$WARN_BYTES" ] || echo "WARNING: the archive is over 500 MB; switch to deduplicating backups"

# Only now, with a new archive in place, prune older ones.
for old in $(cd "$SPOOL" && ls | retention_drop "$KEEP_DAYS" 0); do
  rm -f -- "${SPOOL:?}/${old:?}" "${SPOOL:?}/${old:?}.sha256"
done
exit 0
