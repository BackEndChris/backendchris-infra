#!/usr/bin/env bash
# One-time (and safely repeatable) installation of the backup job on the server. Run from the
# root-owned checkout, pinned to the approved commit:
#
#   sudo -H bash /srv/infra/backups/server/install.sh --infra-commit <SHA> \
#     --recipient <age1... working key> --recipient <age1... recovery key> \
#     --pull-key 'ssh-ed25519 AAAA... comment'
#
# It installs the Ubuntu package `age`, creates the account backup-pull (no password, no sudo, no
# groups but its own, one forced-command SSH key), the spool folder, the systemd service and timer,
# makes the first backup and runs verify.sh. It does not change sshd, sudo, Docker or the firewall.
# All three values are public keys; private keys never belong on the server.
set -euo pipefail
umask 022

INFRA_DIR=/srv/infra
SPOOL=/var/backups/backendchris
CONF=/etc/backchris-backup
LIB=/usr/local/lib/backchris
USER_=backup-pull
HOME_=/var/lib/backup-pull

die() { echo "STOP: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

commit="" pull_key="" recipients=()
while [ $# -gt 0 ]; do
  case "$1" in
    --infra-commit) commit="${2:-}"; shift 2 ;;
    --recipient) recipients+=("${2:-}"); shift 2 ;;
    --pull-key) pull_key="${2:-}"; shift 2 ;;
    *) die "unknown option $1" ;;
  esac
done

step "Prerequisites"
[ "$(id -u)" = 0 ] || die "run with sudo"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "--infra-commit must be the full SHA"
[ "$(git -C "$INFRA_DIR" rev-parse HEAD)" = "$commit" ] || die "the checkout is not at the approved commit"
[ -z "$(git -C "$INFRA_DIR" status --porcelain)" ] || die "the checkout has local changes"
[ "${#recipients[@]}" = 2 ] || die "give exactly two --recipient keys (working and recovery)"
for r in "${recipients[@]}"; do [[ "$r" =~ ^age1[0-9a-z]{58}$ ]] || die "not an age public key: $r"; done
[ "${recipients[0]}" != "${recipients[1]}" ] || die "the two recipients must differ"
[[ "$pull_key" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]+(\ [A-Za-z0-9@._-]+)?$ ]] || die "--pull-key must be one ssh-ed25519 public key line"
ssh-keygen -l -f - <<<"$pull_key" >/dev/null || die "--pull-key is not a valid public key"
docker inspect portfolio-portfolio-db-1 >/dev/null 2>&1 || die "the portfolio database is not there"

step "Package"
command -v age >/dev/null 2>&1 || { apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q age; }
age --version

step "Pull account"
id "$USER_" >/dev/null 2>&1 || useradd --system --user-group --home-dir "$HOME_" --no-create-home --shell /bin/sh "$USER_"
usermod --lock --shell /bin/sh --home "$HOME_" "$USER_"
[ "$(id -nG "$USER_")" = "$USER_" ] || die "$USER_ belongs to other groups: $(id -nG "$USER_")"
# Root owns the home, so the account can write nothing in it, including its own key list.
install -d -o root -g root -m 755 "$HOME_" "$HOME_/.ssh" "$LIB"
install -o root -g root -m 755 "$INFRA_DIR/backups/server/backup-serve.sh" "$LIB/backup-serve"
printf 'restrict,command="%s/backup-serve" %s\n' "$LIB" "$pull_key" >"$HOME_/.ssh/authorized_keys"
chown root:root "$HOME_/.ssh/authorized_keys"
chmod 644 "$HOME_/.ssh/authorized_keys"

step "Folders and public keys"
install -d -o root -g "$USER_" -m 750 "$SPOOL"
install -d -o root -g root -m 755 "$CONF"
printf '%s\n' "${recipients[@]}" >"$CONF/recipients"
chown root:root "$CONF/recipients"
chmod 644 "$CONF/recipients"

step "Schedule"
for u in backchris-backup.service backchris-backup.timer; do
  install -o root -g root -m 644 "$INFRA_DIR/backups/server/$u" "/etc/systemd/system/$u"
done
systemctl daemon-reload
systemctl enable --now backchris-backup.timer

step "First backup"
systemctl start backchris-backup.service || { journalctl -u backchris-backup.service -n 30 --no-pager; die "the first backup failed"; }
journalctl -u backchris-backup.service -n 5 --no-pager
cat "$SPOOL/status"
systemctl list-timers backchris-backup.timer --no-pager

step "Verification"
bash "$INFRA_DIR/server/verify.sh" backendchris.dev --private || die "verify.sh reported failures"
echo
echo "BACKUP INSTALLATION COMPLETE. Restorability is NOT yet proven: run the restore check on your PC."
