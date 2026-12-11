# Phase 1: Portfolio on the server

This repo's Phase 1 is the PRD's roadmap phase 2, which the portfolio repo calls its "Phase 1". It covers only the **infrastructure side**. The app is built and recorded in `backendchris-portfolio` (integration contract: its `docs/infra-handoff.md`, read at `f869a9f`).

Starts after Phase 0 closes (a private qualification before that is proposed in `docs/private-qualification.md`, not approved). **No public launch** in this phase: the PRD gates it on the admin panel. Caddy keeps serving the placeholder.

## Milestones

| # | Milestone | Who | Done when |
| --- | --- | --- | --- |
| 1.1 | `/srv/portfolio` clone and its `.env` (from `env-examples/portfolio.env.example`) | You, guided | Directory owned by `root` (`docs/decisions/0006`), `.env` mode 600 |
| 1.2 | The portfolio's server acceptance run | You, or Claude over SSH if approved | Deploy, upgrade, rollback, restore and reboot recovery pass; no published ports; memory within limits |
| 1.3 | Temporary owner-only route, then remove it | Both | See below |
| 1.4 | Backups, recovery and a restore from the off-server copy | Both | Restore works from a dump copied to your PC |
| 1.5 | Close, and hand results to the portfolio conversation | Both | Server-dependent criteria recorded |

## Temporary owner-only route (approved 2026-12-10)
- A rule on `backendchris.dev`: requests from the owner's IPv4 reach `portfolio-app:8000`; everyone else gets the placeholder.
- Fail-closed: with no address configured, it matches nobody. The address lives only in `caddy/.env` on the server, never in Git.
- Non-sensitive placeholder content only.
- **It is not authentication** and must never stand in for it, in particular for the future admin panel. Others behind the same shared (carrier-grade NAT) address could reach it.
- Removed when 1.3 is done.

Not yet written or tested.

## Disk space safeguard (approved 2026-12-10)
A database restore loads a second copy next to the live one and keeps the old database until it is removed by hand.

- Infra: add a free-space check to `server/verify.sh` (fail-closed, with tests), before Phase 0 closes.
- Before every restore: free space of at least 2.5 times `pg_database_size('portfolio_db')`, and drop old `portfolio_db_replaced_*` databases once the restore is confirmed.
- **Portfolio gap, to report to the portfolio conversation:** `scripts/deploy.sh` (read at `f869a9f`) has no free-space check before a deploy dump or a restore. This repo does not change it.
- Image builds grow the Docker build cache. Limit it without removing the running or previous image.

## Resources (provisional estimates, to be measured on the server)
- Memory caps now: Caddy 256 MB, app 256 MB, database 512 MB; up to 256 MB more during a deploy.
- Disk: roughly 8 to 10 GB used of 40 GB.

## Backups
Qualification uses a dump copied to the owner's PC. That is not nightly and does not meet the launch requirement; paid off-server storage is a separate decision before public launch.

## Open decisions
- Log retention period, with the move of Docker logs to journald (approved in principle; policy to be presented before implementation).
- Automatic reboots: deferred until monitoring and recovery procedures exist.
- Publishing images to GHCR and deploying from CI: not approved.
