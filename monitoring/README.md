# Monitoring

## Uptime checks (Phase 0)

An outside service checks the site every few minutes and emails you when it stops answering. It has to run somewhere other than the server: a server can't report its own outage.

| Monitor | Type | Interval | Alert to |
| --- | --- | --- | --- |
| `https://backendchris.dev` | HTTPS, expects status 200 | 5 min | Your email |
| `https://pokemon.backendchris.dev/health` | HTTPS | 5 min | Your email _(Phase 4)_ |
| `https://routewise.backendchris.dev/health` | HTTPS | 5 min | Your email _(Phase 4)_ |

Service: a free uptime-monitoring plan, for example UptimeRobot (account sign-up needs your approval). The service also warns before the certificate expires, which catches a broken auto-renewal.

## Later phases
- **Phase 1:** `/health` and `/ready` endpoints on the portfolio, plus Docker health checks.
- **Phase 4:** RouteWise quota alerts (80% and 100% of the cap).
