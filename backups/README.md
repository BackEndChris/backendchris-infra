# Backups

Nightly encrypted backup of the portfolio, pulled to the owner's PC (milestone 1.4, `docs/phase-1.md` P1-C).

| File | Runs on | Purpose |
| --- | --- | --- |
| `server/install.sh` | server, once, as root | package `age`, account `backup-pull`, spool, timer, first backup |
| `server/backup.sh` | server, by the timer (04:00 Europe/Berlin) | one encrypted archive in `/var/backups/backendchris` |
| `server/backup-serve.sh` | server | the only thing the `backup-pull` key can run: list, status, download |
| `pc/install-task.ps1` | PC, once | copies the pull scripts to `%USERPROFILE%\bc-backups` and schedules them |
| `pc/pull.sh`, `pc/run-pull.ps1` | PC, daily and at logon | fetch what is missing, verify, keep 7 daily and 4 weekly, notify on failure |
| `pc/verify-restore.sh` | PC, by the owner | decrypt, restore into a throwaway database, check |

**Keys.** The server holds two public keys and cannot read its own backups. The private halves (working key, recovery key) stay with the owner; either one opens every archive; losing both loses every backup. They never go to the server, this repository or an assistant.

**Contents of an archive:** database dump and fingerprint from one snapshot, the `.env` files, release state, `identity.env` if present, Caddy's certificate storage, `MANIFEST` (Infra and Portfolio commits, image IDs and digests, base image digests, root certificate fingerprint) and hashes of every file.

**Images.** Database and Caddy images are pinned by digest and can be fetched again exactly. The app image is built on the server and has no registry digest: it is rebuilt from the recorded commit and base digests, and the rebuilt image ID will differ.

**Manual backups.** `sudo systemctl start backchris-backup.service` makes another archive; retention keeps only the newest archive per day, on the server and on the PC, so a manual backup replaces that day's automatic one. If the earlier one still matters (a verified pre-deployment archive, for example), verify it, then copy it from `%USERPROFILE%\bc-backups\archives` to `%USERPROFILE%\bc-backups\keep` before the next pull. Pull by starting the scheduled task, not by running `run-pull.ps1` yourself:
```powershell
Start-ScheduledTask -TaskName 'backendchris backup pull'
Get-Content "$env:USERPROFILE\bc-backups\pull.log" -Tail 5
```
The log's last `stored` line names the new archive.

**Uploads** (pictures) are in the archive as `media.tar` since the portfolio release with the admin panel. Phase 4 adds the Pokemon database.

Recovery: `runbooks/RESTORE_TEST.md` and `runbooks/DISASTER_RECOVERY.md`. Tests: `tests/test_backups.sh`, `tests/test_run_pull.ps1`.
