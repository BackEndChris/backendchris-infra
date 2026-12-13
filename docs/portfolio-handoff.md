# Note for the Portfolio conversation (relayed by the owner)

From `backendchris-infra`, 2026-12-10 (decision 0006). It changes item 3 of "Infra must provide" in the Portfolio's `docs/infra-handoff.md`. The infra conversation does not edit that repository.

- `deploy` has **no Docker access** (not in the `docker` group).
- `/srv/portfolio` is owned by `root`, as are its `.env` (mode 600), `state/` and `backups/`. Nothing in it may be writable by anyone else.
- Update the clone with `sudo -H git -C /srv/portfolio ...`.
- Run scripts as `sudo -H scripts/build_image.sh <sha>` and `sudo -H scripts/deploy.sh ...`. No script change is expected; the server acceptance run must confirm this.
- Acceptance-run commands (`docker ps`, `docker stats`, `docker exec`, `docker logs`) also need `sudo`.
- Container logs are in journald: `sudo docker logs` still works. Retention is 14 days (at most about 15); the privacy page should state the same period.
- Compose creates `portfolio_backend` from `10.200.0.0/16`. `web` and Caddy's `172.30.0.2` are unchanged.
- Cleanup must keep the images named in `state/current` and `state/previous`.
- Caddy moves from 2.10.2 to `2.11.9-alpine` (pinned by digest in `caddy/compose.yml`). Rehearse against that version; 2.11.6 added default idle timeouts and a 16 KiB request header limit.
- Caddy serves `/impressum` and `/datenschutz` from private files on the server, also after the launch. The Portfolio links to both (footer) and holds no controller name or address. Its `/privacy` page and the infra privacy notice must be reconciled before launch.

## Revised milestone order (2026-12-11, `docs/roadmap.md`)
- The server acceptance run now happens **before** anything is public, while Phase 0 is still open. No DNS records and no trusted certificate exist during it.
- Only the owner's address can reach the app, at `https://backendchris.dev` mapped on their PC, with a certificate from Caddy's private authority. Everyone else gets no response.
- Use **fictional data only**: no real names, addresses or e-mail recipients. Do not send mail to real people.
- The app listens as `portfolio-app:8000` on `web` and trusts forwarded addresses only from `172.30.0.2`, as before.
- Nothing in the app or its scripts may depend on public DNS or a publicly trusted certificate.
- Before public activation the test data and database are removed; provide the exact commands.

## Update 2026-12-11 (P1-A)
- At `f869a9f`, item 3 of "Infra must provide" still says the deploy user owns `/srv/portfolio` and has Docker access. That is superseded: root owns it, `deploy` has no Docker access, and all scripts run with `sudo -H` (above). Please update that item.
- Infra runs the unchanged `scripts/build_image.sh` and `scripts/deploy.sh` as root through its own reviewed wrapper; nothing is needed from you unless the drill fails.
- Still open for you: `scripts/deploy.sh` has no free-space check before a deploy dump or a restore. Infra checks before the restore only.
- Only fictional or `[PLACEHOLDER]` content is used on the server.

## Update 2026-12-12 (P1-A closed, P1-B proposed)
- Corrections wanted in `docs/infra-handoff.md`: (1) Caddy's fictional legal pages carry `PRIVATE-TEST`, not `[PLACEHOLDER]`; `[PLACEHOLDER]` is the app's seed content, and neither may appear in the real pages. (2) Caddy keeps no access log (none is configured); the app's request log is the only one, 14 days (about 15) in journald (Infra decision 0008). (3) The status line, "read at `f8d4317`" and "`ec2f1f3` or later" are stale.
- Infra intends to requalify `78c0a84` (P1-B: full drill from `f869a9f`, refused restore, legal route checks); nothing is needed from you unless it fails.

## Update 2026-12-12 (P1-B closed)
- `78c0a84` passed the renewed qualification on the server (full drill from `f869a9f`, refused restore, restore equality, legal route contract, reboot), with infra `9bfcede`. Record that SHA in "Renewed live qualification". Rollback onto a newer schema was not exercised (both at `0002`).

## Update 2026-12-13 (backups, P1-C)
Contract Infra now depends on; please keep or announce changes: `scripts/deploy.sh` takes its lock as the directory `state/lock` (mkdir, removed with rmdir, no trap before it is taken). Infra's nightly backup takes the same lock for a few seconds at 04:00 Europe/Berlin, so a deploy started then is refused and can be repeated. The backup also reads `.env`, `state/current`, `state/previous` and the Dockerfile's `image@sha256` pins.

