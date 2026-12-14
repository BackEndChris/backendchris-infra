# Launch candidate qualification (one run, covering L1 to L4)

One live deployment and recovery qualification of the **final** Portfolio commit, instead of one per milestone. Intermediate releases are not deployed. The server keeps `78c0a84` until then. Pushing, pinning and each public step need the owner's approval.

## Before it can run (Infra, once the candidate is named)
1. Read the candidate's handoff, migrations, `compose.yml` and `deploy.sh`.
2. Extend `server/portfolio-qualify.sh` and its tests for what it adds: the media volume (create, deploy, restore, mount) and the admin routes. It does not cover them today.
3. Rehearse locally with the real images, then push and pin the reviewed Infra commit.

## The run (private mode; owner types sudo)
| Step | What must pass |
| --- | --- |
| Admin key | `server/admin-secret.sh`, before the deploy, so the container starts with it |
| Deploy, upgrade from `78c0a84`, rollback onto the newer schema, redeploy | app ready each time; the old release serves with the new tables |
| Database and media restore | rows and files equal what was live |
| Route through Caddy | headers once, `/admin` 404 before setup, visitor address in the log |
| Admin login, with a throwaway account | works over HTTPS; session cookie `Secure`; a post from another origin is refused; the sixth attempt is refused |
| Upload | a picture is stored and served; over 10 MB is refused; it survives a container recreate and a redeploy |
| Backup, pull, `verify-restore.sh` with both keys | database, uploads and the admin key recovered; no login attempts in the archive; every picture the database names is restored |
| Replace both pictures, back up again, then restore the **earlier** database dump and media together | after each step, the pictures the database names are the files served; after the restore, the earlier pictures show again |
| Resources and reboot | limits hold under light load; everything returns after a reboot |
| Reset | throwaway account and fictional data removed, **before** any real content |

Then the owner creates the real account on the server, in their own terminal (it prints the authenticator key and recovery codes once; do not copy that output anywhere else):

```bash
sudo docker exec -it portfolio-app python -m app.admin setup
```

Then `go-public.sh --stage preview`, content entry, and `--stage launch` (`GO_PUBLIC.md`).

## Admin access after launch
Default: `/admin` answers only the owner's address (`--owner-ip`). The home address changes often; run the launch command again with the new one. `--admin-public` leaves it to the two-factor login, if editing from elsewhere is needed.
