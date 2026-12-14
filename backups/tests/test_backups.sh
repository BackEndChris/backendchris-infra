#!/usr/bin/env bash
# Tests for the backup job, the pull account, the PC pull and the restore check. Needs Docker.
# 1. inner.sh in a throwaway container: real PostgreSQL, age, sshd and installer.
# 2. verify-restore.sh here, with real Docker containers, on the archive that run produced.
# Keys are generated for the test and deleted with it.
#
#   bash backups/tests/test_backups.sh
# Optional, for a run against the real app: APP_REPO=<portfolio clone> APP_SHA=<commit>
# SEED_SQL=<plain dump of a seeded database>. Without them the app check is reported as not done.
# AGE=<command> if age is not installed here (default: a wrapper that uses the test container).
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
IMG=bc-backup-test
F=0 N=0
t() { local d="$1"; shift; N=$((N + 1)); if "$@" >/dev/null 2>&1; then echo "ok    $d"; else echo "FAIL  $d"; F=$((F + 1)); fi; }
host() { if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else echo "$1"; fi; }
dk() { MSYS_NO_PATHCONV=1 docker "$@"; }

W="$(mktemp -d)"
trap 'rm -rf -- "${W:?}"' EXIT
mkdir "$W/in" "$W/out"
[ -z "${SEED_SQL:-}" ] || cp "$SEED_SQL" "$W/in/seed.sql"
dk build -q -t $IMG backups/tests >/dev/null || { echo "cannot build the test image"; exit 1; }
dk run --rm --cap-add SYS_CHROOT -v "$(host "$ROOT"):/repo:ro" -v "$(host "$W/in"):/in:ro" -v "$(host "$W/out"):/out" \
  -e TEST_PORTFOLIO_SHA="${APP_SHA:-}" $IMG bash /repo/backups/tests/inner.sh
inner=$?

echo
echo "== verify-restore.sh with real containers"
if [ -z "${AGE:-}" ]; then
  if command -v age >/dev/null 2>&1; then AGE=age; else
    # Decrypt inside the test image: first line on stdin is the key, the rest is the archive.
    cat >"$W/age" <<EOF
#!/usr/bin/env bash
key="" out="" in=""
while [ \$# -gt 0 ]; do case "\$1" in -d) shift ;; -i) key="\$2"; shift 2 ;; -o) out="\$2"; shift 2 ;; *) in="\$1"; shift ;; esac; done
[ "\$key" = - ] && key=/dev/stdin
line="\$(grep -m1 '^AGE-SECRET-KEY-' "\$key")"
{ printf '%s\n' "\$line"; cat "\$in"; } | MSYS_NO_PATHCONV=1 docker run --rm -i --network none $IMG sh -c 'umask 077; read -r k; echo "\$k" >/tmp/k; exec age -d -i /tmp/k' >"\$out"
EOF
    chmod +x "$W/age"
    AGE="$W/age"
  fi
fi
export AGE
A="$(ls "$W"/out/*.tar.age | head -n 1)"
V=(bash backups/pc/verify-restore.sh)
app=()
[ -z "${APP_REPO:-}" ] || app=(--app-repo "$APP_REPO")
"${V[@]}" --key "$W/out/work.key" ${app[@]+"${app[@]}"} "$A" >"$W/full.log" 2>&1; rc=$?
cat "$W/full.log"
t "full restore check passes" test $rc = 0
t "database fingerprint matched" grep -q '^PASS  tables, row counts and content hashes' "$W/full.log"
t "uploaded files restored and matched" grep -q '^PASS  uploaded files unpack and match their hashes (3 files)' "$W/full.log"
t "named pictures are restored" grep -q '^PASS  every picture the database names is restored (1 named)' "$W/full.log"
t "no login attempts were restored" grep -q '^PASS  no login attempts are in the backup' "$W/full.log"
t "certificates matched" grep -q '^PASS  root certificate fingerprint' "$W/full.log"
t "replacement server is never claimed" grep -q '^NOT PERFORMED' "$W/full.log"
if [ -n "${APP_REPO:-}" ]; then
  t "the real release serves the restored data" grep -q '^PASS  the recorded release serves' "$W/full.log"
else
  t "without the app, that check is not claimed" grep -q '^NOT CHECKED  the app' "$W/full.log"
fi
t "the admin key is found with the account" grep -q '^PASS  the admin account has its ADMIN_SECRET_KEY' "$W/full.log"
"${V[@]}" --key "$W/out/work.key" "$W"/out/nokey/*.tar.age >"$W/nokey.log" 2>&1
t "a picture that does not match its name is reported" grep -q '^FAIL  every picture the database names' "$W/nokey.log"
t "an account without its key is reported as a failure" grep -q '^FAIL  the admin account has its ADMIN_SECRET_KEY' "$W/nokey.log"
"${V[@]}" --key "$W/out/recovery.key" --decrypt-only "$A" >"$W/rec.log" 2>&1
t "the recovery key alone decrypts and the hashes match" grep -q 'All checks passed' "$W/rec.log"
t "decrypt-only claims no restore" grep -q 'were NOT restored' "$W/rec.log"
grep -m1 '^AGE-SECRET' "$W/out/work.key" | "${V[@]}" --key - --decrypt-only "$A" >"$W/paste.log" 2>&1
t "a key given on the keyboard works" grep -q '^PASS  decrypts with this key' "$W/paste.log"
"${V[@]}" --key "$W/out/other.key" --decrypt-only "$A" >"$W/other.log" 2>&1
t "a wrong key is reported as a failure" grep -q '^FAIL  decrypts' "$W/other.log"
cp "$A" "$W/out/bc-backup-20000101T000000Z.tar.age"; echo x >>"$W/out/bc-backup-20000101T000000Z.tar.age"
cp "$A.sha256" "$W/out/bc-backup-20000101T000000Z.tar.age.sha256"
"${V[@]}" --key "$W/out/work.key" "$W/out/bc-backup-20000101T000000Z.tar.age" >"$W/bad.log" 2>&1
t "a damaged archive is not reported as restorable" test $? != 0
"${V[@]}" --key "$W/out/work.key" --export "$W/export" "$A" >"$W/exp.log" 2>&1
t "a passed restore check exports for the server" test $? = 0
t "the export holds the dump, pictures and hashes, no .env" test "$(ls "$W/export" | tr '\n' ' ')" = "EXPORT.SHA256 FINGERPRINT SHA256SUMS media.tar portfolio_db.dump "
t "the printed hash is that of the export list" grep -qF -- "--sums-sha256 $(sha256sum <"$W/export/EXPORT.SHA256" | cut -d' ' -f1)" "$W/exp.log"
"${V[@]}" --key "$W/out/work.key" --export "$W/export" "$A" >/dev/null 2>&1
t "an existing export folder is refused" test $? != 0
"${V[@]}" --key "$W/out/work.key" --decrypt-only --export "$W/export2" "$A" >/dev/null 2>&1
t "no export without the full check" test $? != 0 -a ! -e "$W/export2"
"${V[@]}" --key "$W/out/work.key" --export "$W/export3" "$W"/out/nokey/*.tar.age >/dev/null 2>&1
t "a failed check exports nothing" test ! -e "$W/export3"
t "no throwaway containers or networks are left" bash -c '[ -z "$(docker ps -aq --filter name=bc-restore)$(docker network ls -q --filter name=bc-restore)" ]'
echo
echo "restore test: $N checks, $F failed"
[ "$F" = 0 ] && [ "$inner" = 0 ]
