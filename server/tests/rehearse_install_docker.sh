#!/usr/bin/env bash
# Rehearse server/install-docker.sh in a throwaway Ubuntu 24.04 container that
# boots systemd. Runs on a PC with Docker (Git Bash on Windows is fine).
#
#   bash server/tests/rehearse_install_docker.sh up      # create, boot, load HEAD into /srv/infra
#   docker exec bc-rehearsal bash /srv/infra/server/install-docker.sh
#   bash server/tests/rehearse_install_docker.sh down    # remove only what "up" created
#
# --privileged is needed for systemd and for a Docker daemon inside the
# container (cgroups, mounts, namespaces, firewall rules). That is wide access
# to the Docker host's kernel (on Windows: the VM your other containers share),
# so run only reviewed code in it. No host folder, Docker socket or SSH agent
# is mounted, and units that would change the host (devices, kernel settings,
# clock, disk trim) are masked. 172.31.1.0/24 copies the server's gateway
# subnet and must be unused on this PC.
export MSYS_NO_PATHCONV=1
set -euo pipefail
NAME=bc-rehearsal
NET=$NAME-net
cd "$(dirname "$0")/../.."

up() {
  local work
  work="$(mktemp -d)"
  if command -v cygpath >/dev/null; then work="$(cygpath -m "$work")"; fi # Windows git and docker
  cat >"$work/boot.sh" <<'BOOT'
#!/bin/bash
set -e
export DEBIAN_FRONTEND=noninteractive
if [ ! -e /root/.booted ]; then
  apt-get update -qq
  apt-get install -y -qq systemd systemd-sysv rsyslog sudo openssh-server iproute2 python3 curl gpg ca-certificates git >/root/boot-apt.log 2>&1
  for u in systemd-udevd.service systemd-udevd-control.socket systemd-udevd-kernel.socket systemd-udev-trigger.service \
    systemd-modules-load.service systemd-sysctl.service systemd-binfmt.service proc-sys-fs-binfmt_misc.automount \
    proc-sys-fs-binfmt_misc.mount systemd-timesyncd.service systemd-journald-audit.socket sys-kernel-debug.mount \
    sys-kernel-config.mount sys-kernel-tracing.mount sys-fs-fuse-connections.mount dev-hugepages.mount dev-mqueue.mount \
    systemd-remount-fs.service fstrim.timer apt-daily.timer apt-daily-upgrade.timer e2scrub_all.timer getty.target console-getty.service; do
    ln -sf /dev/null "/etc/systemd/system/$u"
  done
  useradd -m -s /bin/bash -G sudo,users deploy
  rm -f /usr/sbin/policy-rc.d # as on a server: packages start their services
  touch /root/.booted
fi
exec /sbin/init
BOOT
  docker network inspect "$NET" >/dev/null 2>&1 ||
    docker network create --label "$NAME" --subnet 172.31.1.0/24 --gateway 172.31.1.1 "$NET" >/dev/null
  docker volume create --label "$NAME" "$NAME-docker" >/dev/null
  docker volume create --label "$NAME" "$NAME-containerd" >/dev/null
  docker create --name "$NAME" --label "$NAME" --privileged --cgroupns=private --network "$NET" \
    --memory 4g --cpus 4 --tmpfs /run --tmpfs /run/lock --stop-signal SIGRTMIN+3 \
    -v "$NAME-docker:/var/lib/docker" -v "$NAME-containerd:/var/lib/containerd" \
    ubuntu:24.04 bash /root/boot.sh >/dev/null
  git bundle create "$work/repo.bundle" HEAD >/dev/null 2>&1
  (cd "$work" && docker cp boot.sh "$NAME:/root/boot.sh" && docker cp repo.bundle "$NAME:/root/repo.bundle")
  rm -rf "$work"
  docker start "$NAME" >/dev/null
  wait_boot
  docker exec "$NAME" bash -c 'set -e; umask 022; mkdir -p /srv; git init -q /srv/infra; git -C /srv/infra pull -q /root/repo.bundle HEAD
    install -m 644 /srv/infra/server/sshd-hardening.conf /etc/ssh/sshd_config.d/10-hardening.conf
    systemctl restart ssh; echo "loaded $(git -C /srv/infra rev-parse --short HEAD)"'
}
wait_boot() {
  docker exec "$NAME" bash -c 'for i in $(seq 1 150); do
    case "$(systemctl is-system-running 2>/dev/null)" in running | degraded) exit 0 ;; esac; sleep 2; done; exit 1'
}
down() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker volume rm "$NAME-docker" "$NAME-containerd" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}
case "${1:-}" in
  up) up ;;
  wait) wait_boot ;;
  down) down ;;
  *) echo "usage: $0 up|wait|down" >&2; exit 64 ;;
esac
