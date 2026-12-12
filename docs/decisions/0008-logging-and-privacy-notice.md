# 0008: Logging for private qualification, and the privacy notice before launch

Status: accepted 2026-12-12 (owner). Amends nothing; read with 0006 (journald, 14 days).

## Context
During P1-A we confirmed live that the portfolio app writes one access-log line per request (visitor address as forwarded by Caddy, time, method, path, status) to stdout, which Docker sends to journald and keeps 14 days (at most about 15). Caddy has no access log configured. The privacy notice template (`legal/datenschutz.html.template`) currently says there is no access log and that error logs may keep the address up to 15 days. That sentence does not describe the app's behaviour.

## Decision
- Keep the application's access logging as it is.
- Keep Caddy's access logging disabled (the Caddyfile has no `log` directive; Caddy's own error output still goes to journald).
- Retention stays as in 0006: 14 days, about 15 at most.
- **Before public activation the privacy notice must describe the logging and retention that actually exist at that time**: what is recorded, why (delivering the site, finding faults, protecting it against misuse), the legal basis, the retention period, and the hosting provider and server location. The owner decides the final wording; legal verification stays mandatory.
- Any later change to logging (a Caddy access log, an app change, other retention) changes the notice in the same step.

## Why
The app's request log is useful for fault-finding and abuse handling during the private phase and costs nothing in privacy while only the owner can reach the site. Removing it would be a Portfolio change and a loss of diagnostics; adding a Caddy access log would add a second record of the same data. The only wrong thing is a notice that contradicts the facts.

## Alternatives
- Disable the app's access log: honest notice, no log. Needs a Portfolio change and loses diagnostics.
- Add a Caddy access log: more data, no new benefit.

## Consequences
- Public activation has a gate: the notice matches the actual logging and retention. `docs/roadmap.md` step 7 lists it.
- The template text is not edited now; the owner supplies the final wording with the other real legal facts.
