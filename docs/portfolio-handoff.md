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
