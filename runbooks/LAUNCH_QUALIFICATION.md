# R3: launch candidate qualification (one run, private mode)

Candidate `8936d894d520f9678d66d72d676b35e697920824`, over the deployed `78c0a8464b787ae0755a84ac05768f9427c80e89`. Source: the Portfolio's final handoff (2026-12-14). `INFRA` below is the approved infra commit.

The whole run stays private. It needs no public DNS, no public certificate, no open firewall and no legal details, so it does not wait for R2 or the legal decision. A phone authenticator works: the phone only shows the code, you type it into the PC browser. Running it before R2 also avoids taking a public placeholder offline for the drill.

Stop at the first `STOP` or `FAIL` and send the output. `upgrade` can be run again after a fix; `deploy.sh` itself restores the old release if a deploy fails.

## Sequence
Server commands run in an SSH session as `deploy`. PC commands run in Git Bash, in the infra repository.

| # | Where | Step |
| --- | --- | --- |
| 1 | Hetzner | Web rules of `backendchris-web` (TCP 80, TCP 443, UDP 443): your **current** address `/32`. Never Any IPv4 |
| 2 | server | Pin `INFRA`, reload Caddy privately with your address |
| 3 | server | `baseline`: confirms what is deployed. Read only |
| 4 | server | `upgrade`: backup, admin key, build, upgrade, rollback, redeploy, route |
| 5 | server | Create the throwaway admin account |
| 6 | PC | Route check, then the browser checks, with your phone |
| 7 | server, PC | Back up, pull, verify with both keys, export |
| 8 | PC, server | Change the content, restore the server from the exported copy |
| 9 | server | Visitor addresses, resources, reboot, check |
| 10 | server | `launch-reset`: **deletes the fictional data.** Needs your approval |

```bash
# 2
sudo -H git -C /srv/infra fetch
sudo -H git -C /srv/infra checkout --detach INFRA
sudo -H bash /srv/infra/server/qualify-private.sh --owner-ip <your IPv4> --commit INFRA
# 3 and 4
C="--infra-commit INFRA --portfolio-commit 8936d894d520f9678d66d72d676b35e697920824 --old-commit 78c0a8464b787ae0755a84ac05768f9427c80e89"
sudo -H bash /srv/infra/server/portfolio-qualify.sh baseline $C
sudo -H bash /srv/infra/server/portfolio-qualify.sh upgrade $C
```

**5.** In your own terminal; it prints the authenticator key and recovery codes once. Do not copy that output anywhere else. Use a throwaway email and password: the account is deleted in step 10.
```bash
sudo docker exec -it portfolio-app python -m app.admin setup
```

**6.** `bc-qual-root.crt` is the file step 2 left in your server home; copy it to the PC.
```bash
OWNER_CHECK_ADMIN=on OWNER_CHECK_CURL_OPTS=--ssl-revoke-best-effort bash server/owner-route-check.sh <server IPv4> bc-qual-root.crt
```
Then in the qualification browser profile:

| Check | Expected |
| --- | --- |
| Log in with the code from your phone | dashboard |
| The same code again, in a private window | refused |
| Change one text (keep the `[PLACEHOLDER]` texts), upload a photo of several megabytes and a link preview picture | visible at once on the public page |
| Log out, reload the last admin page | login page |
| Last: six wrong logins | the sixth is refused (429). Wait 15 minutes before logging in again |

**7.**
```bash
sudo -H bash /srv/infra/server/portfolio-qualify.sh backup --infra-commit INFRA
```
On the PC, start the task "backendchris backup pull", then run both checks. The second uses the recovery key.
```bash
bash backups/pc/verify-restore.sh --key <operating key file> --app-repo ../backendchris-portfolio --export ~/bc-restore --latest
bash backups/pc/verify-restore.sh --key - --decrypt-only --latest
```
The first prints `--sums-sha256 <hash>`.

**8.** In the browser, replace **both** pictures and change a text. Then:
```bash
scp -4 -r -i ~/.ssh/id_ed25519_backendchris ~/bc-restore deploy@<server IPv4>:bc-restore
```
```bash
sudo -H bash /srv/infra/server/portfolio-qualify.sh restore --infra-commit INFRA --files /home/deploy/bc-restore --sums-sha256 <hash>
```
Log in again: the earlier pictures and text are back. Delete `~/bc-restore` on the server and on the PC (they hold the database, unencrypted).

**9.**
```bash
sudo -H bash /srv/infra/server/portfolio-qualify.sh visitor --infra-commit INFRA
sudo -H bash /srv/infra/server/portfolio-qualify.sh measure --infra-commit INFRA
sudo reboot
```
After reconnecting:
```bash
sudo -H bash /srv/infra/server/portfolio-qualify.sh check --infra-commit INFRA
```

**10.** Removes the containers, the database and picture volumes, local dumps and release records, then starts the candidate empty with `--init`. It first keeps a copy in `/var/backups/portfolio-qualification/`. It runs only once, and refuses after the site has been public.
```bash
sudo -H bash /srv/infra/server/portfolio-qualify.sh launch-reset --infra-commit INFRA --yes-delete-qualification-data
```
Encrypted backups made before it hold fictional data: never restore them. They age out by themselves.

## After R3: production release
Content can be entered while the site is still private.

1. Create the real account (step 5 command, real email and a new password).
2. Enter the content, following the Portfolio's `docs/admin-runbook.md`.
3. `sudo docker exec portfolio-app python -m app.release` must exit 0; read every public page.
4. Back up the real data and pass `verify-restore.sh` on it.
5. Legal details, DNS, firewall and `go-public.sh --stage launch` (`GO_PUBLIC.md`), each after your approval.

## Admin access after launch
Default: `/admin` answers only the owner's address (`--owner-ip`). The home address changes often; run the launch command again with the new one. `--admin-public` leaves it to the two-factor login, if editing from elsewhere is needed. This rule applies only in public mode, so it is checked locally (Caddy runtime tests) and by `go-public.sh` at launch, not in R3.

## Not covered
A replacement server (restore level 4) is not performed.
