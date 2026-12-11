# Certificate expiry check (until monitoring, M0.7)

Caddy renews on its own when a third of a certificate's lifetime is left. Nobody sends a warning if that fails, so check by hand.

**When:** weekly, after any Caddy, DNS or firewall change, and at the start of each infra session once the site is public.

**How**, from your PC in Git Bash, in the repository folder:

```bash
bash server/check-cert.sh backendchris.dev
```

Two `PASS` lines are expected. `FAIL` with under 25% left means renewal has been failing for a while. Then, on the server:

```bash
sudo -H docker logs --since 72h caddy-caddy-1 2>&1 | grep -iE 'error|renew|obtain'
```

Check the usual causes: Cloudflare records still correct and "DNS only", ports 80 and 443 open in the firewall, no AAAA record, Let's Encrypt rate limits. Do not delete `caddy_data` to "retry": it makes rate limits worse.

**M0.7:** choose a monitor that also alerts on certificate expiry, or keep this check. Whether a free plan includes it must be verified.
