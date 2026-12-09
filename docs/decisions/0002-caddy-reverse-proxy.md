# 0002: Caddy as the reverse proxy

**Status:** accepted, 2026-12-09

## Context
Three apps share one server and one domain, and every hostname needs HTTPS.

## Decision
Caddy is the only container reachable from the internet. It routes by hostname (`backendchris.dev`, `pokemon.backendchris.dev`, `routewise.backendchris.dev`) and handles certificates automatically. Its image is pinned to an exact version.

## Why
- Automatic certificates from Let's Encrypt, including renewal, with no extra tooling.
- The whole configuration is one short, readable file (`caddy/Caddyfile`).
- By default, Caddy ignores `X-Forwarded-For` headers sent by visitors and sets its own, so the apps behind it can trust the client IP it reports (see 0004).

## Alternatives considered
- **Nginx + Certbot:** very common and well documented, but needs a separate certificate tool, renewal scheduling and a longer config.
- **Traefik:** discovers containers automatically through Docker labels. Powerful, but its config is spread across labels and harder to read for three fixed sites.

## Consequences
- The `caddy_data` volume holds the certificates. Losing it means requesting all certificates again, and Let's Encrypt limits how often that can happen. It's part of the backup set.
- Caddy upgrades are deliberate: change the pinned tag, read the release notes, restart.
