# Going public

Each public stage needs the owner's approval first. Nothing here buys anything. Undo: `PUBLIC_ROLLBACK.md`.

| Stage | Visitors get | Owner gets |
| --- | --- | --- |
| `placeholder` | placeholder page, real legal pages | the same |
| `preview` | the same | the Portfolio, including `/admin`, from one address |
| `launch` | the Portfolio | the same |
| `private` | nothing | private certificates, as during qualification |

## R2: what the placeholder launch needs
State on 2026-12-14: no DNS records for the domain (none for mail either), firewall open to the owner's address only, server pinned before R1.

| Requirement | Who |
| --- | --- |
| Decision on publishing name and postal address, ideally with legal advice. The templates in `legal/` are a draft | owner |
| A contact mailbox that works, and its provider's name. The domain cannot receive mail yet: use an existing address, or set up forwarding first | owner |
| Name and address of the data protection authority of your federal state | owner |
| Data processing agreement accepted in the Hetzner account | owner |
| Account with an outside uptime monitor (free plan) | owner |
| R1 passing CI, and the approval to pin it on the server | Claude, owner |
| Approval to go public | owner |

## Steps, in order
Steps 1 to 3 publish nothing. Server commands run in an SSH session as `deploy`.

**1. Pin the reviewed commit** (private; also makes the nightly backup use it)
```bash
sudo -H git -C /srv/infra fetch
sudo -H git -C /srv/infra checkout --detach <approved SHA>
sudo -H bash /srv/infra/server/verify.sh backendchris.dev --private
sudo systemctl start backchris-backup.service
```
Every line of `verify.sh` must say `PASS` or `DEFERRED`.

**2. Legal details.** The first command creates the file if it is missing; fill in every line, then render again.
```bash
sudo -H bash /srv/infra/server/render-legal.sh
sudo nano /srv/legal/identity.env
sudo -H bash /srv/infra/server/render-legal.sh
```
Proofread what will be public: `sudo cat /srv/legal/public/impressum.html /srv/legal/public/datenschutz.html`. Do not paste them anywhere.

**3. Certificate contact:** `sudo grep ^ACME_EMAIL /srv/infra/caddy/.env` must show a real address of yours, not the example.

**4. DNS** (Cloudflare): `A` record `@` and `A` record `www`, both to the server's IPv4, **DNS only** (grey cloud), TTL 5 minutes. No `AAAA`. Then wait 30 minutes: resolvers remember that the name did not exist.

**5. Firewall** (Hetzner, `backendchris-web`): for TCP 80, TCP 443 and UDP 443 replace your address with Any IPv4 (`0.0.0.0/0`). Leave SSH and IPv6 as they are. Visitors are still dropped by Caddy until step 6.

**6. Switch.** This is the public moment: the domain appears in public certificate logs and cannot be removed from them.
```bash
sudo -H bash /srv/infra/server/go-public.sh --commit <approved SHA> --stage placeholder
```
It checks DNS and the details first, renders the pages, restarts Caddy, waits for trusted certificates, checks what is served and runs `verify.sh`. On any failure it restores the previous settings by itself. Let's Encrypt limits repeated failures, so fix the cause before running again.

## Check from outside
The server cannot see what the internet sees.
- From the PC: `bash server/check-cert.sh backendchris.dev` (two `PASS`), and `/`, `/impressum`, `/datenschutz` answer 200; `http://` redirects.
- From a phone on mobile data: the same pages, with no certificate warning.
- Set up monitoring (`monitoring/README.md`).

## Server drill after publication
`portfolio-qualify.sh` only runs in private mode, so the public page is offline while it runs:

```bash
sudo -H bash /srv/infra/server/go-public.sh --commit <SHA> --stage private --owner-ip <your IPv4>
```
Run the drill as before, then switch back with `--stage placeholder` or `preview`. Finish all drills and resets **before** entering real content: `reset` deletes the database.

## Preview and launch
The qualification (`LAUNCH_QUALIFICATION.md`) is private and comes first; it does not need R2. The Portfolio release must be deployed and qualified on the server first, with `ADMIN_SECRET_KEY` in `/srv/portfolio/.env` and the owner's account created (`docs/decisions/0009`).

```bash
sudo -H bash /srv/infra/server/go-public.sh --commit <SHA> --stage preview --owner-ip <your IPv4>
```
Your home address changes often: run it again with the new one. From another network `/admin` shows 404.

```bash
sudo -H bash /srv/infra/server/go-public.sh --commit <SHA> --stage launch --owner-ip <your IPv4>
```
`/admin` then answers only that address (run it again when it changes). `--admin-public` instead leaves `/admin` to the app's two-factor login.
Launch also requires `python -m app.release` to pass and the last backup to have succeeded. It renders the privacy notice that describes the app. Then repeat the outside checks, and log in to `/admin` from outside once.

To take the app off again: `--stage placeholder`. To close the site: `--stage private --owner-ip <IPv4>`.
