# Backups

Nothing to back up yet: Phase 0 has no databases and no uploads. Caddy's certificates can be re-requested if lost.

**Phase 1** adds:
- a nightly `pg_dump` of `portfolio_db` and a copy of the uploads volume,
- an off-server destination (for example a Hetzner Storage Box; **paid, needs approval** at that point),
- a retention rule (for example 7 daily and 4 weekly copies).

**Phase 4** adds `pokemon_db` to the same schedule.

The restore procedure lives in `runbooks/RESTORE_TEST.md`.
