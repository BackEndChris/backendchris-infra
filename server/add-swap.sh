#!/usr/bin/env bash
# Adds the 2 GB swap file from server/SETUP.md step 5b.
# Usage (on the server): sudo bash add-swap.sh
# Refuses to touch an existing swap file or active swap. Stops on the first error.
set -euo pipefail

SWAPFILE=/swapfile
SYSCTL=/etc/sysctl.d/99-swappiness.conf

die() { echo "STOP: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run with sudo"
[ ! -e "$SWAPFILE" ] || die "$SWAPFILE already exists"
active="$(swapon --show --noheadings)" || die "could not list swap"
[ -z "$active" ] || die "swap is already active: $active"
free_kb="$(df --output=avail -k / | tail -n 1 | tr -d ' ')"
[ "$free_kb" -gt $((6 * 1024 * 1024)) ] || die "less than 6 GB free on /"

# Remove the half-made file if anything fails before swap is on.
trap 'rm -f "$SWAPFILE"' EXIT
fallocate -l 2G "$SWAPFILE"
chmod 600 "$SWAPFILE"
mkswap "$SWAPFILE"
swapon "$SWAPFILE"
trap - EXIT

cp /etc/fstab /etc/fstab.bak
grep -q "^$SWAPFILE " /etc/fstab || echo "$SWAPFILE none swap sw 0 0" >> /etc/fstab
echo 'vm.swappiness=10' > "$SYSCTL"
sysctl -p "$SYSCTL"

# Prove the fstab entry works before any reboot.
findmnt --verify
swapoff "$SWAPFILE"
swapon -a

echo "== result"
ls -l "$SWAPFILE"
swapon --show
free -h
cat /proc/sys/vm/swappiness
grep "^$SWAPFILE " /etc/fstab
