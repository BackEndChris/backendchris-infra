# 0003: Four independent repos; secrets only on the server

**Status:** accepted, 2026-12-09

## Context
The apps must deploy independently, and the shared server configuration needs version control too.

## Decision
- One repo per app (`backendchris-portfolio`, `pokemon-api`, `routewise`), plus this repo for shared infrastructure.
- No repo contains real secrets. Each holds `.env.example` templates. Real `.env` files exist only on the server, readable only by their owner (`chmod 600`).

## Why
- Separate repos mean separate histories, CI pipelines, images and release cycles: a change to RouteWise can never break a portfolio deploy.
- Secrets in Git stay in the history forever, even after deletion, and leak whenever the repo is shared or made public.

## Alternatives considered
- **Monorepo with git subtree:** simpler to clone, but it couples the deploy lifecycles that the architecture keeps separate.
- **A secrets manager (Vault, Doppler, cloud secret stores):** useful for teams and many servers. For one admin and one server, permission-restricted files are enough and add no moving parts.

## Consequences
- After rebuilding a server, the `.env` files have to be recreated from a secure personal copy (for example a password manager). `runbooks/DISASTER_RECOVERY.md` lists every one of them.
