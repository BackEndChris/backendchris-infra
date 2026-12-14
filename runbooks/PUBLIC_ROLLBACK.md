# Taking the public site down or back

State before first activation: no A, AAAA, CAA, MX or TXT records; no Caddy container.

## Stop serving, fastest first
1. **Without logging in:** in the Hetzner Console, remove the inbound rules TCP 80, TCP 443 and UDP 443 from `backendchris-web`. Takes effect in seconds; SSH stays open. Add them back to resume.
2. **On the server:** `cd /srv/infra/caddy && sudo -H docker compose down`. Never add `-v`: it deletes the certificates and their keys.
3. **DNS:** in Cloudflare, delete the `A @` and `A www` records. With TTL 300 most resolvers forget them within minutes.

To take only the app off the site, or to keep it running for yourself only, use `server/go-public.sh` (`GO_PUBLIC.md`). By hand: set `SITE_MODE=private` and `OWNER_IP` in `caddy/.env`, then `sudo -H docker compose up -d --force-recreate` (certificates change to Caddy's private ones).

## A bad configuration change
Validate before reloading (`server/SETUP.md` step 10). To go back to an earlier reviewed commit:

```bash
sudo -H git -C /srv/infra checkout --detach <earlier commit>
cd /srv/infra/caddy && sudo -H docker compose up -d
```

Check that the earlier commit does not bring back a Caddy version with known security problems (`ae0e2d6` and before pin 2.10.2). If in doubt, stop serving and fix forward.

## What cannot be undone
The domain, `www` and the issue time stay in public certificate logs. The server address may stay in DNS history services. Browsers that visited keep requiring HTTPS (`.dev` requires it anyway).
