# Going public

Each public stage needs the owner's approval first. Nothing here buys anything. Undo: `PUBLIC_ROLLBACK.md`.

| Stage | Visitors get | Owner gets |
| --- | --- | --- |
| `placeholder` | placeholder page, real legal pages | the same |
| `preview` | the same | the Portfolio, including `/admin`, from one address |
| `launch` | the Portfolio | the same |
| `private` | nothing | private certificates, as during qualification |

## Before the first public stage
1. **Legal decision (owner).** Name and postal address appear in the Impressum and privacy notice. Check what is required, ideally with legal advice, and agree the data processing terms in the Hetzner account. Read the notice templates in `legal/`: they are a draft, not legal advice.
2. **Details on the server:** `sudo -H bash /srv/infra/server/render-legal.sh`, fill in `/srv/legal/identity.env`, run it again.
3. `/srv/infra` is at the approved commit, and `ACME_EMAIL` in `caddy/.env` is real.
4. **DNS (owner, Cloudflare):** `A @` and `A www` to the server, **DNS only** (grey cloud), TTL 300, no AAAA.
5. **Firewall (owner, Hetzner):** TCP 80, TCP 443 and UDP 443 open to any IPv4. Leave SSH as it is. Until the next step, private mode still drops everyone but the old owner address.

## Switch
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
The Portfolio release must be deployed and qualified on the server first, with `ADMIN_SECRET_KEY` in `/srv/portfolio/.env` and the owner's account created (`docs/decisions/0009`).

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
