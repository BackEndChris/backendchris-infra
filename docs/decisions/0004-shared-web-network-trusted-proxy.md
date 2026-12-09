# 0004: A shared `web` network with a fixed Caddy address

**Status:** accepted, 2026-12-09

## Context
Caddy has to reach each app, and the portfolio has to call the project APIs, without publishing any app ports to the internet. The apps also need the real visitor IP for rate limiting.

## Decision
- `caddy/compose.yml` creates a bridge network named `web` with the subnet `172.30.0.0/24`. Caddy always gets `172.30.0.2`.
- Each app's web container joins `web` as an external network. Each database joins only its own app's private network.
- Each app trusts forwarded headers only from `172.30.0.2`. For FastAPI with Uvicorn: `--proxy-headers --forwarded-allow-ips 172.30.0.2`.

## Why
- Behind a proxy, every request seems to come from the proxy. The real visitor IP arrives in the `X-Forwarded-For` header, but a visitor can also send that header themselves to fake their IP and dodge rate limits. Trusting it only from Caddy's fixed address closes that gap.
- Databases stay off the shared network, so a compromised app can't even see another app's database.

## Consequences
- Every app's Compose file must declare `networks: web: external: true`, and the `caddy` stack must be started first so the network exists.
- The subnet must not clash with other Docker networks on the server; `172.30.0.0/24` is outside Docker's default ranges.
