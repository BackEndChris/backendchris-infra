# Roadmap (revised 2026-12-11)

Approved change: qualify the server privately **before** public activation. Nothing else in the architecture changes. Each live step still needs its own approval.

| Order | Work | Public? | Status |
| --- | --- | --- | --- |
| 1 | 0.1 to 0.5: repository, domain, server, hardening, Docker | No | **Done** (15-day log retention check pending) |
| 2 | Caddy, legal page templates, private mode (repository) | No | **Done** |
| 3 | Private Caddy on the server (`docs/private-qualification.md`) | No | **Done** (2026-12-11, M0.6) |
| 4 | 1.1 Portfolio clone, 1.2 server acceptance run, 1.3 owner-only route | No | P1-A **closed** 2026-12-12 (Portfolio `f869a9f`); P1-B **closed** 2026-12-12 (`78c0a84`, infra `9bfcede`) |
| 5 | 1.4 backups, recovery, restore from the off-server copy | No | Proposed as P1-C (`docs/phase-1.md`), needs approval |
| 6 | Remove the private configuration | No | After 3 to 5 |
| 7 | Final legal verification (the privacy notice must describe the actual logging and retention, ADR 0008), then 0.6 public activation: DNS, trusted certificates | **Placeholder only** | Needs approval |
| 8 | 0.7 external monitoring, 0.8 outside checks; closes Phase 0 | | Needs approval |
| 9 | 1.5 close Phase 1, hand results to the Portfolio conversation | | |

- Phase 0 stays **open** until step 8; Phase 1 can reach 1.4 while it is.
- Public activation could come earlier, but finish 3 to 5 first: public mode has no owner-only route.
- The public Portfolio still waits for a working admin panel (Phase 2). Caddy has no public Portfolio mode at all.
