# 0006. Docker through sudo only; root-owned deployment files

Status: accepted 2026-12-10; installed on the server the same day (`docs/phase-0.md`, 0.5).

## Context
Docker has to be installed. Membership of the `docker` group is effectively root without a password. Claude reaches the server over SSH as `deploy`, using a key held in memory on the owner's PC.

## Decision
- `deploy` is **not** in the `docker` group, and nobody else is. Docker commands run with `sudo` and the owner's password.
- Everything run with `sudo` is root-owned and writable by nobody else, including parent directories: `/srv`, `/srv/infra`, later `/srv/portfolio`. Update them with `sudo -H git`.
- Commands under `sudo` must not read the caller's `$HOME` (Docker loads plugins from `$HOME/.docker`). Ubuntu 24.04 does this by default; the install script and `verify.sh` check it rather than change `sudo`'s configuration. _(A `Defaults always_set_home` drop-in was first planned; the rehearsal showed it was unnecessary.)_
- Container logs go to journald (tag `ctr-<name>`), kept 14 days (at most about 15), journal capped at 500 MB, with a daily cleanup timer. rsyslog drops `ctr-` messages. SSH security logs keep Ubuntu's retention.
- Docker's automatic networks use `10.200.0.0/16`, its default bridge `10.201.0.0/24`. `web` stays `172.30.0.0/24`.
- No automatic image pruning. Docker packages are updated by hand.

## Why
It keeps the separation set up in M0.4 with no extra parts, and the Portfolio's scripts work unchanged.

## Alternatives
- `docker` group: convenient, but the loaded key would be root.
- Rootless Docker: hides visitor IPs by default, needs extra settings for ports 80/443, and still gives full control of the apps and their data.
- `NOPASSWD` rule for fixed deploy commands: possible later, needs its own approval.

## Consequences
- The owner runs every Docker command, including status and logs.
- Never run `docker system prune -a` or `docker image prune -a`: the previous release has no container, so they would delete the rollback image, which on this server is the only copy. Before removing an image by hand, read `/srv/portfolio/state/current` and `state/previous` and keep both. `docker builder prune` removes build cache only.
- The off-server backup job (Phase 1) must run as root and hand over its files safely.
- **What this does not protect against:** someone using the loaded `deploy` key can change `deploy`'s own login files and imitate the `sudo` prompt, capturing the password the next time it is typed over SSH. Load the key only while working. A separate admin account with its own key, never loaded into the agent, would close this; not decided.
