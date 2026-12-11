# Disaster recovery

**Use this when** the server is gone or can't be trusted any more: deleted, corrupted, compromised, or the data centre has a long outage.

**Goal:** all three apps running on a fresh server, from backups, with a written record of what happened.

> Outline for now. Each phase fills in its part: Phase 1 adds the portfolio database and uploads, Phase 4 adds the project APIs. The full procedure is rehearsed before launch (Phase 5).

## What you need before starting
- Access to the Hetzner account and the domain registrar (both with 2FA).
- Your SSH key.
- The latest off-server backups (location: _filled in during Phase 1_).
- A secure copy of every `.env` file (for example in a password manager):
  - `/srv/infra/caddy/.env`
  - `/srv/legal/identity.env` (rebuild the pages with `server/render-legal.sh`)
  - `/srv/portfolio/.env` _(Phase 1)_
  - `/srv/pokemon-api/.env` _(Phase 4)_
  - `/srv/routewise/.env` _(Phase 4)_

## Steps
1. Create a new server and attach the firewall, following `server/SETUP.md` steps 2 to 8.
2. Point the DNS records at the new IP (`SETUP.md` step 9).
3. Restore `caddy/.env` and start Caddy (`SETUP.md` step 10).
4. Restore and start the portfolio _(Phase 1; commands are in the portfolio repo's `ROLLBACK.md`, not yet rehearsed on a real server)_:
   1. Clone `backendchris-portfolio` to `/srv/portfolio` as `root` (`sudo -H git`) and restore its `.env`. Run its scripts with `sudo -H` (`docs/decisions/0006`).
   2. Build the image (until images are published): `sudo -H scripts/build_image.sh <sha>`.
   3. First deployment: `sudo -H scripts/deploy.sh <sha> --init`.
   4. Restore the off-server dump: `sudo -H scripts/deploy.sh --restore <dump>`. Check free disk space first (see `docs/phase-1.md`).
5. Restore and start the Pokemon API and RouteWise. _(Phase 4)_
6. Run `sudo -H bash /srv/infra/server/verify.sh backendchris.dev` and check every public page and demo.
7. Write down what happened, how long recovery took, and what to improve.
