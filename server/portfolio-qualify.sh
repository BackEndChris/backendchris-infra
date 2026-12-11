#!/usr/bin/env bash
# Portfolio on the server, private qualification (milestone P1-A, docs/phase-1.md).
# One reviewed, root-owned script with stages. Run on the server with sudo, from the
# root-owned checkout, pinned to the approved infra commit:
#
#   sudo -H bash /srv/infra/server/portfolio-qualify.sh <stage> --infra-commit <SHA> [options]
#
# Stages
#   provision --portfolio-commit <SHA> --old-commit <SHA>
#       clone the public portfolio repo into /srv/portfolio (root-owned), create .env with
#       generated passwords (mode 600, never printed), build both images, measure.
#   drill --portfolio-commit <SHA> --old-commit <SHA>
#       the portfolio's acceptance run: first deployment (old), upgrade (new), rollback,
#       redeploy, dump restore; after every step the exposure and private-access checks;
#       measures CPU, memory, swap and disk throughout.
#   route [--off]
#       FRONT=portfolio in caddy/.env and recreate Caddy (--off removes it again), then
#       check that Caddy reaches the app over the web network and is still private.
#   check
#       the exposure and permission checks alone (also for after a reboot).
#   measure [--seconds N]
#       idle measurement of the running stack (default 300 s).
#
# It never opens a port, never touches DNS, the firewall, sudo, Docker group membership
# or SSH settings, uses fictional content only, and stops at the first failure. Results
# (no secrets) are written to ~/p1a-results of the invoking user.
#
# Safeguards: builds and deployments run one at a time under a guard that stops them if free
# disk drops below 2 GB or available memory plus free swap below 200 MB. After a restore the
# data must match what was live before it (row counts and content hashes per table), and the
# fictional marker must be present. Output passes a redaction filter, and every stage ends by
# scanning the results for the .env passwords and deleting any file that contains one.
#
# Overrides for tests (server/tests/test_portfolio_qualify.sh): INFRA_DIR, PORTFOLIO_DIR,
# PORTFOLIO_URL, TRUST_UID (required owner, default 0), QUAL_SKIP_ROOT=1, QUAL_RESULTS, QUAL_INTERVAL, QUAL_MIN_FREE_GB,
# QUAL_MIN_DISK_MB, QUAL_MIN_MEM_MB, QUAL_GUARD_INTERVAL.
set -uo pipefail
umask 022

INFRA_DIR="${INFRA_DIR:-/srv/infra}"
PDIR="${PORTFOLIO_DIR:-/srv/portfolio}"
PURL="${PORTFOLIO_URL:-https://github.com/BackEndChris/backendchris-portfolio}"
INTERVAL="${QUAL_INTERVAL:-5}"
MIN_FREE_GB="${QUAL_MIN_FREE_GB:-12}"
MIN_DISK_MB="${QUAL_MIN_DISK_MB:-2048}"
MIN_MEM_MB="${QUAL_MIN_MEM_MB:-200}"
GUARD_INTERVAL="${QUAL_GUARD_INTERVAL:-2}"
TRUST_UID="${TRUST_UID:-0}"
APP=portfolio-app
DB=portfolio-portfolio-db-1
CADDY=caddy-caddy-1

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }
sha_ok() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }

STAGE="${1:-}"; [ $# -eq 0 ] || shift
INFRA_COMMIT="" NEW="" OLD="" OFF=0 SECONDS_IDLE=300
while [ $# -gt 0 ]; do
  case "$1" in
    --infra-commit) INFRA_COMMIT="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --portfolio-commit) NEW="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --old-commit) OLD="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --seconds) SECONDS_IDLE="${2:-}"; shift 2 || die "$1 needs a value" ;;
    --off) OFF=1; shift ;;
    *) die "unknown option $1" ;;
  esac
done
case "$STAGE" in provision | drill | route | check | measure) ;; *) die "stage must be provision, drill, route, check or measure" ;; esac
[[ "$SECONDS_IDLE" =~ ^[0-9]+$ ]] || die "--seconds must be a number"
[ "${QUAL_SKIP_ROOT:-0}" = 1 ] || [ "$(id -u)" = 0 ] || die "run with sudo"
sha_ok "$INFRA_COMMIT" || die "--infra-commit must be the full 40-character SHA"
have="$(git -C "$INFRA_DIR" rev-parse HEAD 2>/dev/null)" || die "$INFRA_DIR is not a git checkout"
[ "$have" = "$INFRA_COMMIT" ] || die "infra checkout is at $have, not the approved $INFRA_COMMIT"
[ -z "$(git -C "$INFRA_DIR" status --porcelain 2>/dev/null)" ] || die "infra checkout has local changes"
case "$STAGE" in provision | drill)
  sha_ok "$NEW" || die "--portfolio-commit must be a full SHA"
  sha_ok "$OLD" || die "--old-commit must be a full SHA"
  [ "$NEW" != "$OLD" ] || die "the new and old commits must differ" ;;
esac

# ---------- results and measurement ----------
target_user="${SUDO_USER:-}"
home="${QUAL_RESULTS_HOME:-}"
if [ -z "$home" ] && [ -n "$target_user" ] && [ "$target_user" != root ]; then home="$(getent passwd "$target_user" | cut -d: -f6)"; fi
RESULTS="${QUAL_RESULTS:-${home:+$home/p1a-results}}"
[ -n "$RESULTS" ] || die "no results folder (run with sudo as the admin user)"
mkdir -p "$RESULTS" || die "cannot create $RESULTS"
[ -z "$target_user" ] || chown "$target_user" "$RESULTS" 2>/dev/null || true
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
LOG="$RESULTS/$STAGE-$STAMP.log"
# Output is redacted before it reaches the log: PASSWORD/SECRET/TOKEN assignments and URL passwords.
exec > >(sed -u -E 's/((PASSWORD|PASSWD|SECRET|TOKEN|API_KEY)[A-Za-z_]*=)[^[:space:]]+/\1[redacted]/g; s#(://[^:/@[:space:]]+:)[^@[:space:]]+@#\1[redacted]@#g' | tee -a "$LOG") 2>&1
echo "stage $STAGE, $STAMP, infra $INFRA_COMMIT"

SAMPLES="$RESULTS/samples-$STAGE-$STAMP.csv"
SAMPLER=""
sample_once() {
  local mem swap disk load
  mem="$(free -m | awk '/^Mem:/ {print $3","$7}')" || mem=","
  swap="$(free -m | awk '/^Swap:/ {print $3","$2}')" || swap=","
  disk="$(df -BM --output=used,avail / | awk 'NR==2 {gsub("M",""); print $1","$2}')" || disk=","
  load="$(cut -d' ' -f1 /proc/loadavg)" || load=""
  echo "host,$(date -u +%FT%TZ),$load,$mem,$swap,$disk" >>"$SAMPLES"
  docker stats --no-stream --format '{{.Name}},{{.CPUPerc}},{{.MemUsage}}' 2>/dev/null |
    sed "s/^/ctr,$(date -u +%FT%TZ),/" >>"$SAMPLES" || true
}
sampler_start() {
  echo "kind,time,load_or_name,mem_used_or_cpu,mem_avail_or_mem,swap_used,swap_total,disk_used_mb,disk_avail_mb" >"$SAMPLES"
  ( while :; do sample_once; sleep "$INTERVAL"; done ) &
  SAMPLER=$!
}
sampler_stop() {
  [ -z "$SAMPLER" ] || { kill "$SAMPLER" 2>/dev/null; wait "$SAMPLER" 2>/dev/null; SAMPLER=""; }
  sample_once
}
leak_scan() { # delete any result file that contains one of the generated passwords
  local f v hit
  f="$PDIR/.env"; [ -f "$f" ] || return 0
  for v in $(sed -n 's/^\(POSTGRES_PASSWORD\|APP_DB_PASSWORD\)=//p' "$f"); do
    [ "${#v}" -ge 16 ] || continue
    for hit in $(grep -rlF -- "$v" "$RESULTS" 2>/dev/null); do
      rm -f -- "$hit"; echo "WARNING: a result file contained a password and was deleted: ${hit##*/}" >&2
    done
  done
  return 0
}
trap '[ -z "$SAMPLER" ] || sampler_stop; leak_scan' EXIT
summary() {
  echo; echo "== Measurements ($SAMPLES)"
  awk -F, '
    $1=="host" { n++; if ($3+0>l) l=$3+0; if ($4+0>m) m=$4+0; if ($6+0>s) s=$6+0; st=$7
                 if (mina=="" || $9+0<mina) mina=$9+0; if ($8+0>du) du=$8+0 }
    $1=="ctr" { v=$5; split(v,a," "); x=a[1]; u=x; gsub(/[0-9.]/,"",u); gsub(/[A-Za-z]/,"",x); x+=0
                if (u=="GiB") x*=1024; else if (u=="KiB") x/=1024; else if (u=="B") x/=1048576
                if (x>cm[$3]) cm[$3]=x; c=$4; gsub("%","",c); if (c+0>cc[$3]) cc[$3]=c+0 }
    END { printf "samples: %d\npeak load (1 min): %.2f\npeak memory used: %d MB\npeak swap used: %d of %d MB\npeak disk used: %d MB, lowest free: %d MB\n", n, l, m, s, st, du, mina
          for (k in cm) printf "container %s: peak memory %.0f MB, peak CPU %.1f%%\n", k, cm[k], cc[k] }' "$SAMPLES"
}

# ---------- resource guard ----------
resources_ok() { # fail-closed: unreadable numbers count as a problem
  local avail swapfree disk
  avail="$(free -m | awk '/^Mem:/ {print $7}')"; swapfree="$(free -m | awk '/^Swap:/ {print $4}')"
  disk="$(df -BM --output=avail / | awk 'NR==2 {gsub("M",""); print $1}')"
  [[ "$avail" =~ ^[0-9]+$ && "$swapfree" =~ ^[0-9]+$ && "$disk" =~ ^[0-9]+$ ]] || return 1
  [ "$disk" -ge "$MIN_DISK_MB" ] && [ $((avail + swapfree)) -ge "$MIN_MEM_MB" ]
}
guarded() { # guarded <label> <command...>: one at a time, stopped if resources run critically low
  local label="$1" pid; shift
  resources_ok || { echo "STOP: not enough memory or disk to start: $label" >&2; return 98; }
  "$@" &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if ! resources_ok; then
      echo "STOP: memory or disk critically low during: $label; stopping it" >&2
      pkill -TERM -P "$pid" 2>/dev/null; kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
      return 99
    fi
    sleep "$GUARD_INTERVAL"
  done
  wait "$pid"
}

# ---------- checks ----------
FAILS=0
ok() { echo "PASS  $1"; }
bad() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }
chk() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

caddy_env() { docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$CADDY" 2>/dev/null; }
private_intact() {
  local e want have
  e="$(caddy_env)" || return 1; [ -n "$e" ] || return 1
  grep -qx 'SITE_MODE=private' <<<"$e" || return 1
  want="$(sed -n 's/^OWNER_IP=//p' "$INFRA_DIR/caddy/.env" | tail -n 1)"
  have="$(sed -n 's/^OWNER_IP=//p' <<<"$e" | tail -n 1)"
  [ -n "$want" ] && [ "$want" = "$have" ]
}
no_published_ports() { local c="$1" out; out="$(docker port "$c" 2>&1)" || return 1; [ -z "$out" ]; }
db_only_backend() {
  local n; n="$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$DB")" || return 1
  [ "$n" = "portfolio_backend " ]
}
app_networks() {
  local n; n="$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$APP")" || return 1
  [ "$(tr ' ' '\n' <<<"$n" | grep -v '^$' | sort | tr '\n' ' ')" = "portfolio_backend web " ]
}
backend_internal() { [ "$(docker network inspect -f '{{.Internal}}' portfolio_backend)" = true ]; }
running_healthy() { [ "$(docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' "$1")" = "running healthy" ]; }
db_running() { [ "$(docker inspect -f '{{.State.Status}}' "$DB")" = running ]; }
web_listeners_only() {
  local l; l="$(ss -Hltn 2>/dev/null)" || return 1; [ -n "$l" ] || return 1
  ! awk '{print $4}' <<<"$l" | grep -E '^(0\.0\.0\.0|\*|\[::\]):' | grep -vE ':(22|80|443)$' | grep -q .
}
no_8000_5432_outside() {
  local l; l="$(ss -Hltn 2>/dev/null)" || return 1
  ! awk '{print $4}' <<<"$l" | grep -vE '^(127\.|\[::1\])' | grep -qE ':(8000|5432)$'
}
perms_ok() {
  [ -d "$PDIR" ] || return 1
  [ -z "$(find "$PDIR" ! -type l \( ! -uid "$TRUST_UID" -o -perm /022 \) -print -quit)" ] || return 1
  local p; p="$(stat -c '%u %a' "$PDIR/..")" || return 1
  [ "${p%% *}" = "$TRUST_UID" ] && [ $((8#${p##* } & 8#022)) -eq 0 ]
}
mode_is() { [ "$(stat -c %a "$1" 2>/dev/null)" = "$2" ]; }

run_checks() {
  local label="$1"
  step "Checks: $label"
  chk "portfolio-app is running and healthy" running_healthy "$APP"
  chk "database is running" db_running
  chk "app publishes no ports" no_published_ports "$APP"
  chk "database publishes no ports" no_published_ports "$DB"
  chk "database is only on the internal backend network" db_only_backend
  chk "app is only on web and backend" app_networks
  chk "backend network is internal (no route out)" backend_internal
  chk "nothing listens on 8000 or 5432 outside loopback" no_8000_5432_outside
  chk "only 22, 80 and 443 listen on public addresses" web_listeners_only
  chk "caddy is still private, same owner address as caddy/.env" private_intact
  chk "$PDIR and its parent are root-owned, not writable by others" perms_ok
  chk "$PDIR/.env is mode 600" mode_is "$PDIR/.env" 600
  chk "$PDIR/state and backups are mode 700" bash -c "[ \"\$(stat -c %a '$PDIR/state')\" = 700 ] && [ \"\$(stat -c %a '$PDIR/backups')\" = 700 ]"
  local domain; domain="$(sed -n 's/^DOMAIN=//p' "$INFRA_DIR/caddy/.env" | tail -n 1)"
  chk "verify.sh --private passes (SSH, Docker group, private access, DNS)" bash "$INFRA_DIR/server/verify.sh" "${domain:-backendchris.dev}" --private
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed at: $label"
}

prereq() {
  step "Prerequisites"
  command -v docker >/dev/null && docker compose version >/dev/null 2>&1 || die "docker compose is not available"
  docker network inspect web >/dev/null 2>&1 || die "the web network does not exist"
  private_intact || die "caddy is not running in private mode (run qualify-private.sh first)"
  [ -d "$INFRA_DIR/caddy" ] || die "no caddy directory"
  echo "web network present, caddy private"
}
disk_ok() {
  local kb; kb="$(df --output=avail -k / | tail -n 1 | tr -d ' ')" || die "cannot read free disk"
  [ "$kb" -ge $((MIN_FREE_GB * 1024 * 1024)) ] || die "less than ${MIN_FREE_GB} GB free on /"
  [ -n "$(swapon --show --noheadings 2>/dev/null)" ] || die "swap is not active"
}

# ---------- stages ----------
provision() {
  prereq; disk_ok
  step "Clone and check out the reviewed commit (root-owned)"
  if [ ! -d "$PDIR/.git" ]; then
    [ ! -e "$PDIR" ] || die "$PDIR exists but is not a git checkout"
    git clone -q "$PURL" "$PDIR" || die "clone failed"
  fi
  git -C "$PDIR" fetch -q origin || die "fetch failed"
  for c in "$NEW" "$OLD"; do git -C "$PDIR" cat-file -e "$c^{commit}" 2>/dev/null || die "commit $c is not in the repository"; done
  git -C "$PDIR" checkout -q --detach "$NEW" || die "checkout failed"
  [ "$(git -C "$PDIR" rev-parse HEAD)" = "$NEW" ] || die "checkout is not at $NEW"
  [ -z "$(git -C "$PDIR" status --porcelain)" ] || die "portfolio checkout has local changes"
  for f in scripts/deploy.sh scripts/build_image.sh deploy/portfolio.env.example compose.yml; do [ -f "$PDIR/$f" ] || die "missing $f"; done

  step "Configuration (.env, mode 600; fictional content only; passwords generated here, never shown)"
  if [ ! -f "$PDIR/.env" ]; then
    ( umask 077
      cp "$PDIR/deploy/portfolio.env.example" "$PDIR/.env.tmp" || exit 1
      sed -i "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$(openssl rand -hex 32)|; s|^APP_DB_PASSWORD=.*|APP_DB_PASSWORD=$(openssl rand -hex 32)|" "$PDIR/.env.tmp" || exit 1
      mv "$PDIR/.env.tmp" "$PDIR/.env" ) || die "cannot create .env"
  else
    echo ".env already exists; kept"
  fi
  chmod 600 "$PDIR/.env"
  grep -qE '^POSTGRES_PASSWORD=[0-9a-f]{64}$' "$PDIR/.env" && grep -qE '^APP_DB_PASSWORD=[0-9a-f]{64}$' "$PDIR/.env" || die ".env passwords are not generated values"
  mkdir -p "$PDIR/state" "$PDIR/backups"; chmod 700 "$PDIR/state" "$PDIR/backups"
  chown -R "$TRUST_UID" "$PDIR" || die "cannot set the owner of $PDIR"

  step "Build both images on the server (measured)"
  sampler_start
  ( cd "$PDIR" && for c in "$OLD" "$NEW"; do echo "building $c"; t0=$SECONDS; guarded "build $c" bash scripts/build_image.sh "$c" >/dev/null || exit 1; echo "build took $((SECONDS - t0)) s"; done ) || die "image build failed"
  sampler_stop
  for c in "$OLD" "$NEW"; do docker image inspect "ghcr.io/backendchris/backendchris-portfolio:$c" >/dev/null 2>&1 || die "image for $c is missing after the build"; done
  docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep backendchris-portfolio
  summary
  echo; echo "PROVISION COMPLETE. Next: the drill stage."
}

deploy_step() { # deploy_step <label> <expected exit> args...
  local label="$1" want="$2"; shift 2
  step "$label"
  local rc=0
  ( cd "$PDIR" && guarded "$label" bash scripts/deploy.sh "$@" ) || rc=$?
  echo "exit code: $rc (expected $want)"
  [ "$rc" = "$want" ] || die "$label: deploy.sh exited $rc; see $PDIR/state/history.log"
  tail -n 3 "$PDIR/state/history.log" 2>/dev/null
}
current_image_is() { [ "$(docker inspect -f '{{.Config.Image}}' "$APP" 2>/dev/null)" = "ghcr.io/backendchris/backendchris-portfolio:$1" ]; }

db_psql() { docker exec "$DB" psql -U postgres -d portfolio_db -Atc "$1"; }
fingerprint() { # one line per table: name|rows|content hash (nothing else, no data is printed)
  local tables t
  tables="$(db_psql "select table_name from information_schema.tables where table_schema='public' and table_type='BASE TABLE' order by 1")" || return 1
  [ -n "$tables" ] || return 1
  for t in $tables; do
    [[ "$t" =~ ^[a-z_][a-z0-9_]*$ ]] || return 1
    db_psql "select '$t', count(*), md5(coalesce(string_agg(x::text, '' order by x::text), '')) from \"$t\" x" | tr -d ' ' || return 1
  done
}
placeholder_rows() { # how many data lines carry the fictional marker
  local n; n="$(docker exec "$DB" pg_dump -U postgres -Fp --data-only portfolio_db | grep -c '\[PLACEHOLDER\]')"
  [[ "$n" =~ ^[0-9]+$ ]] && echo "$n"
}
data_is_fictional_seed() { # the database holds rows, and they are the fictional seed
  local fp="$1" rows n
  rows="$(awk -F'|' '{r+=$2} END {print r+0}' <<<"$fp")"
  [ "$rows" -gt 0 ] || return 1
  n="$(placeholder_rows)" || return 1
  [ "$n" -gt 0 ]
}

drill() {
  prereq; disk_ok
  [ -d "$PDIR/.git" ] && [ -f "$PDIR/.env" ] || die "run the provision stage first"
  for c in "$OLD" "$NEW"; do docker image inspect "ghcr.io/backendchris/backendchris-portfolio:$c" >/dev/null 2>&1 || die "image for $c is missing"; done
  sampler_start
  deploy_step "First deployment of the old release (--init)" 0 "$OLD" --init
  current_image_is "$OLD" || die "the old release is not the one running"
  run_checks "after first deployment"
  deploy_step "Upgrade to the new release" 0 "$NEW"
  current_image_is "$NEW" || die "the new release is not the one running"
  run_checks "after upgrade"
  deploy_step "Rollback" 0 --rollback
  current_image_is "$OLD" || die "rollback did not return to the old release"
  run_checks "after rollback"
  deploy_step "Deploy the new release again" 0 "$NEW"
  current_image_is "$NEW" || die "the new release is not the one running"
  run_checks "after redeploy"

  step "Restore from the newest local dump (disk safeguard first)"
  local dump size_mb need_mb free_mb
  dump="$(ls -1t "$PDIR"/backups/*.dump 2>/dev/null | head -n 1)"
  [ -n "$dump" ] || die "no dump in $PDIR/backups"
  size_mb="$(docker exec "$DB" psql -U postgres -Atc "select pg_database_size('portfolio_db')/1048576" 2>/dev/null)" || die "cannot read the database size"
  [[ "$size_mb" =~ ^[0-9]+$ ]] || die "database size is not a number"
  need_mb=$(( (size_mb + 1) * 5 / 2 ))
  free_mb="$(df -BM --output=avail / | awk 'NR==2 {gsub("M",""); print $1}')" || die "cannot read free disk"
  echo "database ${size_mb} MB, need at least ${need_mb} MB free, have ${free_mb} MB"
  [ "$free_mb" -ge "$need_mb" ] || die "not enough free space for a restore"
  local before after
  before="$(fingerprint)" || die "cannot fingerprint the live data before the restore"
  echo "live data before the restore ($(wc -l <<<"$before") tables, content hashes kept in $RESULTS/fingerprint-before.txt)"
  printf '%s\n' "$before" >"$RESULTS/fingerprint-before.txt"
  data_is_fictional_seed "$before" || die "the live data is empty or is not the fictional seed"
  deploy_step "Restore" 0 --restore "${dump#"$PDIR"/}"
  run_checks "after restore"
  step "Restored data equals the data that was live (rows and content per table)"
  after="$(fingerprint)" || die "cannot fingerprint the restored data"
  printf '%s\n' "$after" >"$RESULTS/fingerprint-after.txt"
  [ "$before" = "$after" ] || { diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") | head -20; die "restored data differs from the data that was live"; }
  data_is_fictional_seed "$after" || die "the restored data is not the fictional seed"
  echo "identical: $(awk -F'|' '{r+=$2} END {print r}' <<<"$after") rows in $(wc -l <<<"$after") tables; fictional marker present"
  step "Drop the database kept by the restore (confirmed above)"
  local old_dbs d
  old_dbs="$(docker exec "$DB" psql -U postgres -Atc "select datname from pg_database where datname like 'portfolio_db_replaced_%'")" || die "cannot list databases"
  for d in $old_dbs; do
    [[ "$d" =~ ^portfolio_db_replaced_[0-9]{14}$ ]] || die "unexpected database name $d"
    docker exec "$DB" psql -U postgres -c "DROP DATABASE \"$d\"" >/dev/null || die "cannot drop $d"
    echo "dropped $d"
  done
  sampler_stop
  summary
  echo; echo "history:"; tail -n 12 "$PDIR/state/history.log"
  echo; echo "DRILL COMPLETE: all steps exited 0 and all checks passed."
}

route() {
  prereq
  [ -d "$PDIR/.git" ] || die "run the provision stage first"
  running_healthy "$APP" || die "the app is not healthy; run the drill first"
  local envf="$INFRA_DIR/caddy/.env"
  [ -f "$envf" ] || die "no caddy/.env"
  if [ "$OFF" = 1 ]; then
    step "Remove FRONT (back to the placeholder)"
    sed -i '/^FRONT=/d' "$envf"
  else
    step "Route the owner to the app (FRONT=portfolio)"
    if grep -qE '^FRONT=' "$envf"; then sed -i 's|^FRONT=.*|FRONT=portfolio|' "$envf"; else printf 'FRONT=portfolio\n' >>"$envf"; fi
  fi
  chmod 600 "$envf"
  ( cd "$INFRA_DIR/caddy" && docker compose up -d ) || die "caddy did not start with the new settings"
  local h="" i cid
  cid="$(cd "$INFRA_DIR/caddy" && docker compose ps -q caddy)"
  for i in $(seq 1 120); do h="$(docker inspect -f '{{.State.Health.Status}}' "$cid" 2>/dev/null)"; [ "$h" = healthy ] && break; sleep 1; done
  [ "$h" = healthy ] || die "caddy is not healthy (status: ${h:-unknown})"
  if [ "$OFF" = 0 ]; then
    chk "caddy reaches the app over the web network" docker exec "$CADDY" wget -q -O /dev/null --timeout=5 http://portfolio-app:8000/health
    grep -qx 'FRONT=portfolio' <(caddy_env) && ok "caddy runs with FRONT=portfolio" || bad "caddy does not run with FRONT=portfolio"
  else
    ! grep -q '^FRONT=' <(caddy_env) && ok "caddy runs without FRONT" || bad "caddy still has FRONT set"
  fi
  [ "$FAILS" = 0 ] || die "$FAILS check(s) failed"
  run_checks "after the route change"
  echo; echo "ROUTE STAGE COMPLETE."
}

case "$STAGE" in
  provision) provision ;;
  drill) drill ;;
  route) route ;;
  check) prereq; run_checks "on request" ;;
  measure)
    prereq; sampler_start
    echo "sampling for ${SECONDS_IDLE} s ..."; sleep "$SECONDS_IDLE"
    sampler_stop; summary ;;
esac
echo
echo "RESULTS in $RESULTS"
exit 0
