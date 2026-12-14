# 0009: Accelerated first release in public stages

Status: accepted 2026-12-14 (owner). Amends the PRD roadmap order and FR6 for the first release.

## Context
The owner needs a public site much sooner than the six-phase plan allows, because of a job search.

## Decision
- The first release is the Portfolio with its admin panel and project write-ups with GitHub links. CV requests, the Pokemon API, RouteWise and the demos follow later, hidden until then.
- Public exposure happens in stages with one script (`server/go-public.sh`): placeholder, owner-only preview, launch.
- Kept as launch requirements: mandatory two-factor admin login, uploads in backups and restore, qualification and rollback of the released version, accurate legal pages, trusted HTTPS, outside monitoring.
- Deferred until after launch: paid backup storage, replacement-server rehearsal, post-quantum keys, `fail2ban`, a dead-man switch, registry and CI deploys, IPv6.
- Caddy opens the app to everyone only with `FRONT=portfolio` **and** `PUBLIC_APP=yes` **and** a privacy notice marked as describing the app.

- After launch `/admin` answers only the owner's address by default; opening it to the app's login is an explicit choice. (Refined 2026-12-14 at the owner's request.)
- One consolidated live qualification of the final launch candidate (`runbooks/LAUNCH_QUALIFICATION.md`).

## Why
A public placeholder finds DNS, certificate and legal problems before the app is ready. An owner-only preview lets content be entered over real HTTPS before anyone else sees the app.

## Alternatives
Leave `/admin` open to everyone behind the login only (kept as an option: the address changes often); launch in one step (every problem appears on launch day).

## Consequences
- Backups live only on the server and the owner's PC at launch; recovery time on a new server is unknown.
- FR6 applies to the first release for the Portfolio only: one database and one hostname, plus `www`.
- Database dumps made before deploys stay on the server without a limit. From Portfolio milestone L3 they, like Infra's backups, hold no login-attempt rows. Choosing a limit is a follow-up.
