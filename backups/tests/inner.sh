#!/usr/bin/env bash
# Runs inside the test container (see test_backups.sh). Real PostgreSQL, age, sshd, useradd, and the
# real install.sh, backup.sh, backup-serve.sh and pull.sh at their production paths. Only docker,
# systemctl, journalctl and apt-get are stand-ins.
set -u
export LC_ALL=C
N=0 F=0
pass() { N=$((N + 1)); echo "ok    $1"; }
failed() { N=$((N + 1)); F=$((F + 1)); echo "FAIL  $1"; }
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else failed "$d"; fi; }
no() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then failed "$d"; else pass "$d"; fi; }

SPOOL=/var/backups/backendchris
PDIR=/srv/portfolio
SHA="${TEST_PORTFOLIO_SHA:-1111111111111111111111111111111111111111}"
DBIMAGE=postgres:18.7-bookworm@sha256:e742a2668255221388004f3a42b6150a2103f5054ab3a4a93ae9e4f01e551c35

# ---------- stand-ins ----------
mkdir -p /stubs /tmp/caddyvol
cat >/stubs/docker <<EOF
#!/usr/bin/env bash
case "\$1" in
  inspect)
    case "\$3" in
      *Running*) cat /tmp/db_running ;;
      *Config.Image*) case "\$4" in *db*) echo $DBIMAGE ;; caddy*) echo caddy:test@sha256:$(printf 'c%.0s' {1..64}) ;; *) echo ghcr.io/backendchris/backendchris-portfolio:$SHA ;; esac ;;
      *.Image*) echo sha256:$(printf 'a%.0s' {1..64}) ;;
      *) echo '[{}]' ;;
    esac ;;
  image) echo sha256:$(printf 'b%.0s' {1..64}) ;;
  volume) case "\${*: -1}" in *media*) [ -d /tmp/mediavol ] && echo /tmp/mediavol || exit 1 ;; *) echo /tmp/caddyvol ;; esac ;;
  exec) shift; [ "\$1" != -i ] || shift; shift; exec "\$@" ;;
  *) exit 1 ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' >/stubs/apt-get
printf '#!/bin/sh\necho journal\n' >/stubs/journalctl
# "systemctl start" runs what the installed unit runs.
cat >/stubs/systemctl <<'EOF'
#!/bin/sh
if [ "$1" = start ]; then exec $(sed -n 's/^ExecStart=//p' "/etc/systemd/system/$2"); fi
echo "$*" >>/tmp/systemctl.log
EOF
chmod +x /stubs/*
export PATH=/stubs:$PATH
echo true >/tmp/db_running

# ---------- fixtures: repositories, .env files, certificates, database ----------
git config --system user.email t@example.test
git config --system user.name test
git config --system --add safe.directory '*'
mkdir -p /srv/infra /srv/legal $PDIR/state
cp -r /repo/backups /repo/server /repo/caddy /srv/infra/
printf '.env\n' >/srv/infra/.gitignore
git -C /srv/infra init -q && git -C /srv/infra add -A && git -C /srv/infra commit -qm test
INFRA_SHA="$(git -C /srv/infra rev-parse HEAD)"
printf 'DOMAIN=example.test\nACME_EMAIL=a@example.test\nSITE_MODE=private\nOWNER_IP=192.0.2.7\n' >/srv/infra/caddy/.env
printf 'SITE_URL=https://example.test\nPOSTGRES_PASSWORD=pgsecret123\nAPP_DB_PASSWORD=appsecret456\n' >$PDIR/.env
chmod 600 $PDIR/.env /srv/infra/caddy/.env
git -C $PDIR init -q
printf 'ARG PYTHON_IMAGE=python:3.13@sha256:%s\n' "$(printf 'd%.0s' {1..64})" >$PDIR/Dockerfile
git -C $PDIR add Dockerfile && git -C $PDIR commit -qm app
# The recorded release is a commit that exists here (or the real one, given by the restore test).
[ -n "${TEST_PORTFOLIO_SHA:-}" ] || SHA="$(git -C $PDIR rev-parse HEAD)"
if [ -n "${TEST_PORTFOLIO_SHA:-}" ]; then
  # Make the given SHA resolve to our Dockerfile commit.
  git -C $PDIR replace --graft HEAD >/dev/null 2>&1 || true
  mkdir -p $PDIR/.git/refs/replace
  git -C $PDIR rev-parse HEAD >"$PDIR/.git/refs/replace/$SHA"
fi
echo "$SHA" >$PDIR/state/current
echo "$SHA" >$PDIR/state/previous
echo "IMAGE_TAG=$SHA" >$PDIR/state/release.env
mkdir -p /tmp/caddyvol/caddy/pki/authorities/local
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj /CN=test-root \
  -keyout /tmp/caddyvol/caddy/pki/authorities/local/root.key -out /tmp/caddyvol/caddy/pki/authorities/local/root.crt 2>/dev/null

POSTGRES_HOST_AUTH_METHOD=trust docker-entrypoint.sh postgres >/tmp/pg.log 2>&1 &
for _ in $(seq 60); do pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1 && break; sleep 1; done
q() { psql -U postgres -d "${2:-portfolio_db}" -qAt -v ON_ERROR_STOP=1 -c "$1"; }
q "CREATE ROLE portfolio_app LOGIN PASSWORD 'appsecret456'" postgres
q "CREATE DATABASE portfolio_db OWNER portfolio_app" postgres
if [ -f /in/seed.sql ]; then
  psql -U postgres -d portfolio_db -qAt -v ON_ERROR_STOP=1 -f /in/seed.sql >/dev/null || failed "load the real seed"
else
  q "CREATE TABLE project(id int primary key, title text, at timestamptz, score float8, blob bytea);
     INSERT INTO project VALUES (1,'[PLACEHOLDER] Grüße | it''s', '2026-01-02 03:04:05+00', 0.1, '\\x00ff'), (2, NULL, now(), 1e300, NULL);
     CREATE TABLE \"Odd name\"(v text); INSERT INTO \"Odd name\" VALUES ('x');
     CREATE SCHEMA extra; CREATE TABLE extra.empty_table(v int); ALTER TABLE project OWNER TO portfolio_app;"
fi

# ---------- the real installer ----------
age-keygen -o /tmp/work.key 2>/dev/null
age-keygen -o /tmp/recovery.key 2>/dev/null
age-keygen -o /tmp/other.key 2>/dev/null
R1="$(age-keygen -y /tmp/work.key)"; R2="$(age-keygen -y /tmp/recovery.key)"
ssh-keygen -q -t ed25519 -N '' -f /tmp/pull_key -C pc-pull
PUB="$(cat /tmp/pull_key.pub)"
install_it() { bash /srv/infra/backups/server/install.sh --infra-commit "$INFRA_SHA" "$@"; }
no "installer refuses one recipient" install_it --recipient "$R1" --pull-key "$PUB"
no "installer refuses the same recipient twice" install_it --recipient "$R1" --recipient "$R1" --pull-key "$PUB"
no "installer refuses a private key as recipient" install_it --recipient "$(grep AGE- /tmp/work.key)" --recipient "$R2" --pull-key "$PUB"
no "installer refuses a pull key with options" install_it --recipient "$R1" --recipient "$R2" --pull-key "command=\"sh\" $PUB"
no "installer refuses another commit" bash /srv/infra/backups/server/install.sh --infra-commit "$(printf '0%.0s' {1..40})" --recipient "$R1" --recipient "$R2" --pull-key "$PUB"
no "a refused installation creates no account" id backup-pull
# verify.sh runs at the end of the installer and fails here (no real server): only its backup section counts.
install_it --recipient "$R1" --recipient "$R2" --pull-key "$PUB" >/tmp/install.log 2>&1
t "installer made the first backup" grep -q '^published bc-backup-' /tmp/install.log
section() { sed -n '/^== Backups/,/^== Disk/p' "$1"; }
section /tmp/install.log >/tmp/verify.txt
# No systemd here, so "enabled/active" are answered by the stand-in.
t "verify.sh backup checks all pass after installation" bash -c 'grep -q "^PASS" /tmp/verify.txt && ! grep -q "^FAIL\|^DEFERRED" /tmp/verify.txt'
[ "$(grep -c '^PASS' /tmp/verify.txt)" = 12 ] && pass "verify.sh ran all 12 backup checks" || { failed "verify.sh ran all 12 backup checks"; cat /tmp/verify.txt; }
install_it --recipient "$R1" --recipient "$R2" --pull-key "$PUB" >/tmp/install2.log 2>&1
t "installer can be run again" grep -q '^published bc-backup-' /tmp/install2.log
t "account has a locked password" bash -c 'passwd -S backup-pull | grep -q "^backup-pull L "'
t "account is in its own group only" test "$(id -nG backup-pull)" = backup-pull
no "account cannot write its key list" su backup-pull -s /bin/sh -c 'echo x >>/var/lib/backup-pull/.ssh/authorized_keys'
no "account cannot write the spool" su backup-pull -s /bin/sh -c "touch $SPOOL/x"
no "account cannot delete a backup" su backup-pull -s /bin/sh -c "rm -f $SPOOL/bc-backup-*"

# ---------- the archive ----------
first="$(cd $SPOOL && ls bc-backup-*.tar.age | tail -n 1)"
t "status says ok" grep -qx 'result=ok' $SPOOL/status
t "archive is not readable by others" test "$(stat -c '%U:%G %a' "$SPOOL/$first")" = root:backup-pull\ 640
no "no plaintext left in the work folder" test -e /run/backchris-backup
no "no secret is readable in the spool" grep -rqa -e appsecret456 -e pgsecret123 -e 192.0.2.7 $SPOOL
no "deploy lock is released" test -e $PDIR/state/lock
dec() { rm -rf /tmp/x; mkdir /tmp/x; age -d -i "$1" "$SPOOL/$first" | tar -C /tmp/x -xf -; }
t "the working key decrypts" bash -c "age -d -i /tmp/work.key $SPOOL/$first | tar -t >/dev/null"
t "the recovery key decrypts on its own" bash -c "set -o pipefail; age -d -i /tmp/recovery.key $SPOOL/$first | tar -t | grep -q MANIFEST"
no "another key does not decrypt" age -d -i /tmp/other.key -o /dev/null "$SPOOL/$first"
dec /tmp/work.key
for k in "infra_commit=$INFRA_SHA" "portfolio_current=$SHA" "db_image=$DBIMAGE" "app_image_id=sha256:a" "app_previous_image_id=sha256:b" "caddy_image=caddy:test@sha256:c" "app_base_image=python:3.13@sha256:d" "caddy_root_sha256="; do
  t "manifest records ${k%%=*}" grep -q "^$k" /tmp/x/MANIFEST
done
t "file hashes match" bash -c 'cd /tmp/x/files && sha256sum --quiet -c ../SHA256SUMS'
[ -f /in/seed.sql ] || t "fingerprint covers every table and schema" test "$(cut -d'|' -f1,2 /tmp/x/FINGERPRINT | tr '\n' ';')" = 'extra.empty_table|0;public."Odd name"|1;public.project|2;'

# ---------- failed runs never touch the last good backup ----------
snapshot() { (cd $SPOOL && sha256sum bc-backup-* 2>/dev/null); }
before="$(snapshot)"
backup() { env "$@" bash /srv/infra/backups/server/backup.sh; }
broken() { # <description> <reason text> <env...>
  local d="$1" why="$2"; shift 2
  no "$d: fails" backup "$@"
  t "$d: status says why" grep -q "^reason=.*$why" $SPOOL/status
  t "$d: previous backups untouched" test "$(snapshot)" = "$before"
  no "$d: no leftovers" bash -c "ls -A $SPOOL | grep -q '\.tmp$' || [ -e /run/backchris-backup ]"
}
mkdir $PDIR/state/lock
broken "a running deployment" "deployment holds" BK_LOCK_WAIT=0
t "a running deployment: its lock is left alone" test -d $PDIR/state/lock
rmdir $PDIR/state/lock
echo "age1$(printf 'q%.0s' {1..58})" >/tmp/bad; echo "$R1" >>/tmp/bad
broken "encryption failure" "encryption failed" BK_RECIPIENTS=/tmp/bad
echo "$R1" >/tmp/one
broken "only one recipient" "exactly two" BK_RECIPIENTS=/tmp/one
broken "low disk" "MB free" BK_MIN_FREE_MB=999999999
echo false >/tmp/db_running
broken "database stopped" "not running"
echo true >/tmp/db_running
mv /tmp/caddyvol /tmp/caddyvol.away
broken "certificate storage missing" "volume"
mv /tmp/caddyvol.away /tmp/caddyvol
printf '#!/bin/sh\nexit 1\n' >/stubs/pg_dump; chmod +x /stubs/pg_dump
broken "pg_dump failure" "pg_dump"
rm /stubs/pg_dump
no "deploy lock is released after failures" test -e $PDIR/state/lock
t "status keeps the last success" grep -qx "last_archive=$(cd $SPOOL && ls bc-backup-*.tar.age | tail -n 1)" $SPOOL/status
mkdir $PDIR/state/lock; echo old >$PDIR/state/lock/backup-owner; sleep 1
t "a lock left by a killed backup is cleared" backup BK_LOCK_WAIT=0
no "and released again" test -e $PDIR/state/lock
# Retention on the server: seven days, only after success.
for d in 01 02 03 04 05 06 07 08 09; do for x in "" .sha256; do echo old >"$SPOOL/bc-backup-202501${d}T040000Z.tar.age$x"; done; done
before="$(snapshot)"
echo false >/tmp/db_running
broken "failure with old copies present" "not running"
echo true >/tmp/db_running
sleep 1
t "a good run prunes" backup
t "seven days are kept" test "$(cd $SPOOL && ls bc-backup-*.tar.age | cut -c11-18 | sort -u | wc -l)" = 7
no "the oldest is gone" test -e $SPOOL/bc-backup-20250101T040000Z.tar.age
rm -f $SPOOL/bc-backup-2025*

# ---------- uploaded files ----------
newest_is() { local a; a="$(cd $SPOOL && ls bc-backup-*.tar.age | tail -n 1)"; rm -rf /tmp/m; mkdir /tmp/m; age -d -i /tmp/work.key "$SPOOL/$a" | tar -C /tmp/m -xf -; grep -qx "$1" /tmp/m/MANIFEST; }
t "no upload volume: recorded as such" newest_is media_files=no-volume
mkdir -p /tmp/mediavol/sub; echo picture >/tmp/mediavol/photo.jpg; echo cv >"/tmp/mediavol/sub/my cv.pdf"; sleep 1
# A picture the site uses, named after its content as the app names it, and a login attempt.
echo portrait >/tmp/mediavol/p; h="$(sha256sum </tmp/mediavol/p | cut -d' ' -f1)"; mv /tmp/mediavol/p "/tmp/mediavol/photo-$h.jpg"
echo half >/tmp/mediavol/upload.tmp
q "CREATE TABLE IF NOT EXISTS content_slot(key text PRIMARY KEY, value text NOT NULL); ALTER TABLE content_slot OWNER TO portfolio_app"
slot() { q "INSERT INTO content_slot(key,value) VALUES ('$1','$2') ON CONFLICT (key) DO UPDATE SET value=EXCLUDED.value"; }
slot photo "/media/photo-$h.jpg"; slot seo_image /static/share.png
q "CREATE TABLE IF NOT EXISTS login_attempt(id int, address text, attempted_at timestamptz); ALTER TABLE login_attempt OWNER TO portfolio_app;
   INSERT INTO login_attempt VALUES (1,'203.0.113.99',now())"
t "with an upload volume the backup succeeds" backup
t "the uploads are counted, without the unfinished one" newest_is media_files=3
t "no login attempt is in the dump" bash -c '! pg_restore -f - /tmp/m/files/portfolio_db.dump | grep -q 203.0.113.99'
t "its table still is" bash -c 'pg_restore -f - /tmp/m/files/portfolio_db.dump | grep -q "CREATE TABLE public.login_attempt"'
no "and it is not compared" grep -q login_attempt /tmp/m/FINGERPRINT
rm /tmp/mediavol/upload.tmp
t "uploads are in the archive, byte for byte" bash -c 'mkdir /tmp/mm && tar -C /tmp/mm -xf /tmp/m/files/media.tar && diff -r /tmp/mm /tmp/mediavol'
mv /tmp/mediavol /tmp/mediavol.away
git -C $PDIR replace -d "$SHA" >/dev/null 2>&1
if [ -z "${TEST_PORTFOLIO_SHA:-}" ]; then
  printf 'volumes:\n  portfolio_media:\n' >$PDIR/compose.yml; git -C $PDIR add compose.yml; git -C $PDIR commit -qm media
  git -C $PDIR rev-parse HEAD >$PDIR/state/current
  before="$(snapshot)"
  broken "declared upload volume missing" "portfolio_media"
  echo "$SHA" >$PDIR/state/current
fi
mv /tmp/mediavol.away /tmp/mediavol; sleep 1
t "and good again once the volume is back" backup
sleep 1
before="$(snapshot)"
slot seo_image "/media/share-$(printf '0%.0s' {1..64}).jpg"
broken "a named picture without its file" "picture the database names"
slot seo_image /static/share.png
t "good again once the name is right" backup
sleep 1

# ---------- real sshd: what backup-pull can and cannot do ----------
mkdir -p /run/sshd; ssh-keygen -A >/dev/null
cp /srv/infra/server/sshd-hardening.conf /etc/ssh/sshd_config.d/10-hardening.conf
# Forwarding is allowed globally (the server default), so a refusal below comes from the key's "restrict".
/usr/sbin/sshd -p 2222 -o UsePAM=yes -E /tmp/sshd.log
chmod 600 /tmp/pull_key
S=(ssh -p 2222 -i /tmp/pull_key -o BatchMode=yes -o IdentitiesOnly=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR backup-pull@127.0.0.1)
for _ in $(seq 20); do "${S[@]}" list >/dev/null 2>&1 && break; sleep 0.5; done
latest="$(cd $SPOOL && ls bc-backup-*.tar.age | tail -n 1)"
t "list works over ssh" bash -c "\"\$@\" list | grep -qx $latest" _ "${S[@]}"
t "status works over ssh" bash -c '"$@" status | grep -qx result=ok' _ "${S[@]}"
"${S[@]}" get "$latest" >/tmp/got
t "download is byte-identical" cmp /tmp/got "$SPOOL/$latest"
for req in "" "sh" "bash -i" "id" "cat /etc/passwd" "get /etc/passwd" "get ../../etc/passwd" "get status" "get .runlock" \
  "get $latest;id" "get $latest ../../etc/passwd" "list;id" "status && id" "rm $SPOOL/$latest" 'get $(id)' "scp -t /tmp/x" "scp -f /etc/passwd"; do
  out="$("${S[@]}" "$req" 2>/dev/null)"; rc=$?
  { [ "$rc" != 0 ] && [ -z "$out" ]; } && pass "refused: '${req:0:30}'" || failed "refused: '${req:0:30}' (rc $rc)"
done
out="$(echo 'id; cat /etc/passwd' | ssh -tt -p 2222 -i /tmp/pull_key -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null backup-pull@127.0.0.1 2>&1)"
no "no interactive shell or terminal" grep -qE 'uid=|root:x:' <<<"$out"
t "no terminal is allocated" grep -qi 'PTY allocation request failed' <<<"$out"
no "no sftp" bash -c 'echo "get /etc/passwd /tmp/stolen" | sftp -b - -P 2222 -i /tmp/pull_key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null backup-pull@127.0.0.1'
no "nothing was copied by sftp" test -e /tmp/stolen
"${S[@]:0:${#S[@]}-1}" -N -o ExitOnForwardFailure=yes -L 127.0.0.1:2299:127.0.0.1:5432 backup-pull@127.0.0.1 2>/tmp/fwd.log &
fp=$!; sleep 1
no "no local port forwarding" pg_isready -h 127.0.0.1 -p 2299
kill $fp 2>/dev/null
no "no remote port forwarding" timeout 5 "${S[@]:0:${#S[@]}-1}" -N -o ExitOnForwardFailure=yes -R 2298:127.0.0.1:22 backup-pull@127.0.0.1
no "password login is refused" ssh -p 2222 -o PubkeyAuthentication=no -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null backup-pull@127.0.0.1 list

# ---------- the PC pull, over that ssh server ----------
cp /srv/infra/backups/pc/pull.sh /srv/infra/backups/lib.sh /tmp/
printf '#!/usr/bin/env bash\nexec %s "$*"\n' "${S[*]}" >/tmp/transport; chmod +x /tmp/transport
DEST=/tmp/pc/archives
mkdir -p /tmp/pc; printf 'HOST=unused\nKEY=unused\nDEST=%s\n' $DEST >/tmp/pc/pull.conf
pull() { BK_TRANSPORT="${TRANSPORT:-/tmp/transport}" bash /tmp/pull.sh /tmp/pc/pull.conf >/tmp/pull.log 2>&1; }
# Several archives waiting, as after the PC was off for days.
missed=""
for h in 72 48 24; do
  n="bc-backup-$(date -u -d "$h hours ago" +%Y%m%dT%H%M%SZ).tar.age"
  echo "day $h" >"$SPOOL/$n"; (cd $SPOOL && sha256sum "$n" >"$n.sha256"); missed="$missed $n"
done
server_count="$(cd $SPOOL && ls bc-backup-*.tar.age | wc -l)"
t "pull succeeds" pull
t "every missed day arrives, not just the newest" bash -c "for n in $missed; do [ -f $DEST/\$n ] || exit 1; done"
t "report counts them all" grep -q "^$server_count new, 0 already here" /tmp/pull.log
copies() { (cd $DEST && sha256sum bc-backup-* 2>/dev/null); }
t "a second pull succeeds" pull
t "and downloads nothing twice" grep -q "^0 new, " /tmp/pull.log
keep="$(copies)"
# A transfer cut short, and a corrupted one.
sleep 1; backup >/dev/null
printf '#!/usr/bin/env bash\ncase "$*" in "get "*.tar.age) /tmp/transport "$@" | head -c 100; exit 0 ;; *) exec /tmp/transport "$@" ;; esac\n' >/tmp/cut; chmod +x /tmp/cut
TRANSPORT=/tmp/cut pull; [ $? = 1 ] && pass "a cut transfer fails the pull" || failed "a cut transfer fails the pull"
t "it is reported" grep -q 'checksum mismatch' /tmp/pull.log
t "no partial file stays" bash -c "! ls -A $DEST | grep -q '^\.part'"
t "earlier copies are untouched" bash -c "cd $DEST && sha256sum --quiet -c <(printf '%s\n' \"\$1\")" _ "$keep"
printf '#!/usr/bin/env bash\ncase "$*" in "get "*.tar.age) exit 255 ;; *) exec /tmp/transport "$@" ;; esac\n' >/tmp/drop; chmod +x /tmp/drop
TRANSPORT=/tmp/drop pull; [ $? = 1 ] && pass "a dropped connection fails the pull" || failed "a dropped connection fails the pull"
t "the next pull recovers the missed archive" pull
t "it arrived" grep -q '^stored bc-backup-' /tmp/pull.log
# The server's copy changes or disappears: ours stays.
newest="$(cd $DEST && ls bc-backup-*.tar.age | tail -n 1)"
echo tampered >>"$SPOOL/$newest"
(cd $SPOOL && sha256sum "$newest" >"$newest.sha256")
ours="$(sha256sum <$DEST/$newest)"
pull; [ $? = 1 ] && pass "a changed server copy is an alarm" || failed "a changed server copy is an alarm"
t "our copy is kept" test "$(sha256sum <$DEST/$newest)" = "$ours"
rm -f "$SPOOL/$newest" "$SPOOL/$newest.sha256"
t "a deleted server copy is not an error" pull
t "and ours is still there" test -e "$DEST/$newest"
printf '#!/usr/bin/env bash\ncase "$*" in list) echo ../../etc/passwd; echo x.tar.age ;; *) exec /tmp/transport "$@" ;; esac\n' >/tmp/evil; chmod +x /tmp/evil
TRANSPORT=/tmp/evil pull; [ $? = 1 ] && pass "unexpected names from the server are refused" || failed "unexpected names from the server are refused"
printf '#!/usr/bin/env bash\nexit 255\n' >/tmp/down; chmod +x /tmp/down
TRANSPORT=/tmp/down pull; [ $? = 1 ] && pass "an unreachable server fails the pull" || failed "an unreachable server fails the pull"
BK_MAX_AGE=0; export BK_MAX_AGE; sleep 1
pull; [ $? = 2 ] && pass "a stale newest copy is an alarm" || failed "a stale newest copy is an alarm"
t "and says so" grep -q 'ALARM  no backup copy' /tmp/pull.log
unset BK_MAX_AGE
broken_run() { backup BK_DB=missing BK_RECIPIENTS=/tmp/one >/dev/null 2>&1; }
broken_run
pull; [ $? = 2 ] && pass "a failed server backup is an alarm on the PC" || failed "a failed server backup is an alarm on the PC"
t "with the reason" grep -q "ALARM  the server's last backup did not succeed: " /tmp/pull.log
t "good again after the next backup" bash -c 'sleep 1; bash /srv/infra/backups/server/backup.sh'
t "and the pull is fine" pull
# Retention on the PC: 7 daily and 4 weekly, pruned only after an error-free run.
for d in $(seq 1 60); do n="bc-backup-$(date -u -d "2025-03-01 +$d days" +%Y%m%d)T040000Z.tar.age"; echo x >$DEST/$n; echo x >$DEST/$n.sha256; done
count() { (cd $DEST && ls bc-backup-*.tar.age | grep -c .); }
all="$(count)"
TRANSPORT=/tmp/down pull
t "nothing is pruned after an error" test "$(count)" = "$all"
t "pull prunes" pull
kept="$(cd $DEST && ls bc-backup-*.tar.age | cut -c11-18 | sort -u)"
t "seven most recent days are kept" test "$(wc -l <<<"$kept")" -ge 7
t "and no more than 7 daily plus 4 weekly" test "$(count)" -le 14
t "the newest survives" test -e "$DEST/$(cd $SPOOL && ls bc-backup-*.tar.age | tail -n 1)"
mkdir $DEST/.lock
t "a second pull at the same time does nothing" bash -c "BK_TRANSPORT=/tmp/down bash /tmp/pull.sh /tmp/pc/pull.conf | grep -q 'another pull'"
touch -d '2 hours ago' $DEST/.lock
t "an old lock is taken over" pull

# ---------- verify.sh notices a broken installation ----------
verify() { bash /srv/infra/server/verify.sh example.test --private >/tmp/v.log 2>&1; section /tmp/v.log; }
catches() { local d="$1" line="$2"; shift 2; "$@"; if verify | grep -q "^FAIL  $line"; then pass "verify.sh: $d"; else failed "verify.sh: $d"; fi; }
catches "a failed last run" "last backup run succeeded" broken_run
catches "stale backups" "newest backup is under 26 hours" bash -c "touch -d '2 days ago' $SPOOL/bc-backup-*.tar.age"
catches "a widened key line" "backup-pull has one restricted" sed -i 's/^restrict,//' /var/lib/backup-pull/.ssh/authorized_keys
catches "a changed forced command" "backup-pull forced command" bash -c 'echo "# x" >>/usr/local/lib/backchris/backup-serve'
catches "an extra group" "backup-pull is in no other group" usermod -aG adm backup-pull
catches "a removed unit (still fails, not deferred)" "backup timer matches" rm /etc/systemd/system/backchris-backup.timer

# Hand a fresh archive to the restore test.
if [ -d /out ]; then
  # An admin account: once without its key in .env (must be caught), once with it.
  q "CREATE TABLE admin_user(id int primary key, email text); INSERT INTO admin_user VALUES (1,'a@example.test'); ALTER TABLE admin_user OWNER TO portfolio_app"
  # Also a picture whose bytes do not match its name: the restore check must notice.
  bad="share-$(printf '0%.0s' {1..64}).jpg"; echo other >"/tmp/mediavol/$bad"; slot seo_image "/media/$bad"
  sleep 1; rm -f $SPOOL/bc-backup-*; backup >/dev/null
  rm "/tmp/mediavol/$bad"; slot seo_image /static/share.png
  mkdir /out/nokey; cp $SPOOL/bc-backup-*.tar.age $SPOOL/bc-backup-*.sha256 /out/nokey/; chmod 755 /out/nokey; chmod 644 /out/nokey/*
  printf 'ADMIN_SECRET_KEY=%s\n' "$(printf 'e%.0s' {1..64})" >>$PDIR/.env
  sleep 1; rm -f $SPOOL/bc-backup-*; backup >/dev/null
  cp $SPOOL/bc-backup-*.tar.age $SPOOL/bc-backup-*.sha256 /tmp/work.key /tmp/recovery.key /tmp/other.key /out/
  chmod 644 /out/*
  # After the line above, which would take the folder's execute bit. Writable, so the host can clean up.
  chmod 777 /out/nokey
fi
echo
echo "$N checks, $F failed"
[ "$F" = 0 ]
