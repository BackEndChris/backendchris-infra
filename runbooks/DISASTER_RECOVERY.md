# Disaster recovery

**Use this when** the server is gone or can't be trusted any more: deleted, corrupted, compromised, or the data centre has a long outage.

**Goal:** all three apps running on a fresh server, from backups, with a written record of what happened.

> Written for the portfolio from milestone 1.4. **Never run end to end:** only the local restore (`RESTORE_TEST.md`, levels 1 to 3) has a procedure that is tested. Times are estimates. Phase 4 adds the project APIs; the full rehearsal is Phase 5.

**Targets:** recovery time 4 hours (estimate). Recovery point: what the newest copy on your PC holds; the server's own spool is lost with the server.

## What you need
- Hetzner account and domain registrar (both with 2FA), your SSH key.
- The newest archive: `%USERPROFILE%\bc-backups\archives` on your PC.
- One private key: the working key (password manager) or the recovery key (offline).
- Both repositories, from GitHub or your local clones.

## 1. Before building anything
```bash
bash backups/pc/verify-restore.sh --key - --app-repo ../backendchris-portfolio --latest
```
Only use an archive that passes. Note `infra_commit`, `portfolio_current`, the image digests and the root certificate fingerprint it prints or records.

**If the server was compromised**, stop here and decide: generate new `.env` passwords, do not restore `caddy_data`, and look at the data before loading it. The old certificate keys must be treated as stolen.

## 2. Unpack on the PC
Into a new folder that no cloud service syncs; delete it when finished:
```bash
mkdir ~/bc-recover && age -d -i <key file> <archive> | tar -C ~/bc-recover -xf -
```
`MANIFEST` lists the identifiers; `files/` holds `portfolio_db.dump`, `portfolio.env`, `caddy.env`, `state/`, `caddy_data.tar` and, if present, `identity.env`.

## 3. New server
1. Create it, attach the firewall, follow `server/SETUP.md` steps 2 to 8 (user `deploy`, SSH hardening, updates, swap, Docker install script). A new server has a new address and new SSH host keys.
2. Clone Infra to `/srv/infra` as root at `infra_commit` (a newer reviewed commit is fine).
3. Copy `files/` to a root-only folder on the server, for example `/root/recover` (`scp` to `deploy`, then `sudo mv`; remove the copy afterwards).

## 4. Restore, in this order
1. `caddy.env` to `/srv/infra/caddy/.env` (mode 600); set the current `OWNER_IP`. Legal pages: restore `identity.env` and run `server/render-legal.sh`.
2. Certificates, **before Caddy first starts**:
   ```bash
   sudo docker volume create caddy_data
   sudo tar -C "$(sudo docker volume inspect -f '{{.Mountpoint}}' caddy_data)" -xpf /root/recover/caddy_data.tar
   ```
3. Start Caddy (`server/SETUP.md` step 10, or `server/qualify-private.sh`).
4. Clone Portfolio to `/srv/portfolio` as root at `portfolio_current`; copy `portfolio.env` to `.env` (mode 600).
5. `sudo -H scripts/build_image.sh <portfolio_current>`, then `sudo -H scripts/deploy.sh <portfolio_current> --init`.
6. Uploaded pictures, if `files/media.tar` is there: after the first deploy has created the volume,
   `sudo tar -C "$(sudo docker volume inspect -f '{{.Mountpoint}}' portfolio_media)" -xpf /root/recover/media.tar` and `sudo chown -R 10001:10001` on the same folder (the app's user). Check the pictures on the site. `ADMIN_SECRET_KEY` comes back with `portfolio.env`; without the same key the admin account must be set up again.
7. `sudo -H scripts/deploy.sh --restore /root/recover/portfolio_db.dump`. Confirm the pages, then drop the `portfolio_db_replaced_*` database (`ROLLBACK.md`).
7. The previous release for rollback, if wanted: build it too and write its SHA to `state/previous`.

## 5. Close up
- Point DNS at the new address (public phase only), update firewall address rules and your SSH config.
- Install backups again (`backups/server/install.sh`; same public keys and pull key) and update `HOST` in `%USERPROFILE%\bc-backups\pull.conf`.
- `sudo -H bash /srv/infra/server/verify.sh backendchris.dev` (`--private` while private) and check every page.
- Delete the unpacked copies. Write down what happened, how long each part took, and what to fix.
