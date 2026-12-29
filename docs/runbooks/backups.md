# Backups

Restic runs on both hosts: a cross-server repo (to the _other_ host, over
sftp) and an offsite OneDrive repo via rclone. Schedules are 02:30
(cross-server) and 03:00 (offsite); homelab02's MariaDB dump for Grimmory
lands at 02:00 so the 02:30 snapshot captures a consistent dump. On
homelab01 each restic job first dumps the whole PostgreSQL cluster to
`/var/backup/postgresql` (`postgresqlBackup.service`); the live data directory
is not backed up. If that dump fails or takes over 15 minutes,
`SystemdUnitFailed` names it and the restic job still runs, carrying the
previous dump. If PostgreSQL cannot start, the dump is skipped, the alert names
`postgresql.service` instead, and the previous dump is carried in the same way.

SQLite databases work the same way, for each service that
[has one listed below](#restoring-a-sqlite-database): each job first copies it to
`/var/backup/<name>/<name>.db` (`backup-sqlite-<name>.service`), and the live
file is not backed up. If the copy fails or takes over 10 minutes,
`SystemdUnitFailed` names that unit, and the snapshot carries the last good copy
as `<name>.prev.db` and no `<name>.db`.

Metrics per job/repo: `restic_backup_last_run_success` and
`..._last_run_timestamp_seconds`. The PostgreSQL dump has its own:
`postgresql_dump_last_success_timestamp_seconds`, 0 if there is no good dump.

Every Saturday `restic-restore-test-<job>.service` restores part of the newest
snapshot in each of homelab01's repositories (11:00 cross-server, 13:00 offsite)
and checks that it is usable. It restores into
`/var/lib/restic-restore-test-<job>`, which it empties afterwards, and cannot
reach the live services. Each service's module says what is tested
(`cg.service.backup.restoreTests`). homelab02 has no tests yet. The metrics are
`restic_restore_test_success` and
`restic_restore_test_last_run_timestamp_seconds`, 0 if the test has never run.

## ResticBackupFailed

**Severity:** warning · **Fires when:** the last run of a named backup job
failed. The notification names the job (`cross-server` / `onedrive`) and host.

### Do now

- `ssh <host> systemctl status restic-backups-<job>.service`
- `journalctl -u restic-backups-<job>.service -n 100` - the tail usually says it all:
  lock contention (two jobs overlapping), network/sftp failure to the peer,
  rclone quota/auth failure for onedrive.

### Dig deeper

- Cross-server failing on BOTH hosts at once = one of them is down or their
  sftp path broke; check the other host first.
- A failed run does not lose old snapshots - this alert says the safety net
  has stopped advancing, and its staleness sibling tells you how long you
  have before that matters.

### Fix

- Transient (network/lock): `systemctl start restic-backups-<job>.service` after the
  cause clears and confirm success.
- Auth/quota: fix credentials in sops (`backups/*` keys), re-run.
- If a repo is corrupted (`restic check` fails), restore-from-the-other-copy
  thinking applies: cross-server and offsite are independent repos.

## ResticBackupStale

**Severity:** warning · **Fires when:** no successful-or-failed run recorded
for 26+ hours - the job stopped running entirely (missed schedules count as
stale only if nothing was recorded; a nightly timer missing once still logs).

### Do now

- `ssh <host> systemctl list-timers 'restic-*'` - last/next trigger times.
- Timer dead vs service never finishing (a hung rclone upload shows as stale,
  not failed): `journalctl -u restic-backups-<job>.service --since yesterday | tail`.
- Is the machine even awake/up overnight? Correlate with UnexpectedReboot /
  TargetDown history.

### Fix

- Restart the timer/service; investigate hangs with `restic stats`-style
  checks only after killing the stuck unit.

## PostgresqlDumpStale

**Severity:** warning · **Fires when:** the last good PostgreSQL dump is over
26 hours old, or there has never been one. The restic jobs can be healthy
throughout: they carry the last good dump, so only the databases in the
snapshots have stopped advancing.

### Do now

- `ssh homelab01 sudo ls -l /var/backup/postgresql` - the newest of `all.sql.gz`
  and `all.prev.sql.gz` is the dump the backups carry.
- `systemctl status postgresql.service postgresqlBackup.service` - PostgreSQL
  down means the dump was skipped, not failed.
- `journalctl -u postgresqlBackup.service --since -2d` - a `pg_dumpall` error,
  or a timeout after 15 minutes, usually a dump waiting on a table lock.

### Dig deeper

- ResticBackupStale firing too: the dump has no timer and only runs as part of
  a restic job, so fix that alert first.
- An `all.in-progress.sql.gz` is what a failed dump left behind. It is
  incomplete; do not restore from it.

### Fix

- Clear the cause, then `systemctl start postgresqlBackup.service`. The alert
  resolves within minutes of a good dump.
- The next restic job takes the new dump offsite. To not wait for it:
  `systemctl start restic-backups-onedrive.service`.

## ResticRestoreTestFailed

**Severity:** warning · **Fires when:** the last weekly restore test could not
restore usable data for the service it names, from the repository it names. The
backup jobs can be healthy throughout: they do not look at what they save.

The live service is not affected. Treat that service as having no backup in that
repository until this passes.

### Do now

- `ssh homelab01 journalctl -u restic-restore-test-<job>.service -n 100`. The
  unit itself reads as successful unless it timed out, so look for `FAILED` and
  the lines above it:

| The log says                             | Meaning                                                                                                                                         |
| ---------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| `has no data in the snapshot`            | The path is missing, or empty, or a symlink. For SQLite, first check `backup-sqlite-<name>.service`: a failed copy leaves only `<name>.prev.db` |
| `integrity_check:` something but `ok`    | The database is damaged. Run the same check on the live one                                                                                     |
| `did not load cleanly`, `unexpected end` | The PostgreSQL dump is incomplete                                                                                                               |
| `has no rows`                            | It restored, but the table is empty. Expected only if the service holds nothing                                                                 |
| `snapshot is over 26 hours old`          | No backup last night: see ResticBackupStale                                                                                                     |
| `could not read the repository`          | Network or credentials: see ResticBackupFailed                                                                                                  |
| It stops part-way                        | Cut off after 2 hours. Tests that had not finished are reported as failed too                                                                   |

### Dig deeper

- Is the other repository's test passing? If so, that copy is good.
- Find the last good snapshot: `restic-<job> snapshots`, then follow the restore
  section below for the service, and stop before it replaces anything.

### Fix

- Clear the cause, then
  `systemctl start restic-backups-<job>.service restic-restore-test-<job>.service`.
  The test waits for the backup. The alert resolves within minutes of a pass.

## ResticRestoreTestStale

**Severity:** warning · **Fires when:** a restore test has not run for 8 days,
or has never run. A test that a deploy has just added fires this until its first
run.

### Do now

- New test: `systemctl start restic-restore-test-<job>.service`, or wait for
  Saturday.
- `ssh homelab01 systemctl list-timers 'restic-restore-test-*'` - last and next
  run.

## Restoring a PostgreSQL database

The dump holds every database and role in the cluster. Do not feed it to the
live cluster: it would load into the databases you are not restoring too. Load
it into a scratch cluster and copy the one database across. As root on
homelab01, with `miniflux` as the example:

1. Fetch the dump. `restic-onedrive` is the same command for the offsite repo.

    ```bash
    restic-cross-server snapshots
    work=$(mktemp -d /var/tmp/pg-restore.XXXXXX)
    restic-cross-server restore <snapshot> --target "$work" --include /var/backup/postgresql
    ls -l "$work/var/backup/postgresql"
    ```

    Use `all.sql.gz`, or `all.prev.sql.gz` if that is the only one: that night's
    dump failed and this is the last good one. Either way, compare the file's
    date with the snapshot's. An older `all.sql.gz` means PostgreSQL was down
    that night, and anything written since that date is not in it. Snapshots
    with neither file predate the dumps and hold a raw data directory that may
    not start.

2. Load it into a scratch cluster, reachable only through a socket in `$work`.
   `role "postgres" already exists` is the one error to expect.

    ```bash
    chown -R postgres "$work"
    cd "$work"
    sudo -u postgres initdb -D "$work/data"
    sudo -u postgres pg_ctl -D "$work/data" -w -l "$work/server.log" \
      -o "-c listen_addresses= -c unix_socket_directories=$work" start
    zcat "$work/var/backup/postgresql/all.sql.gz" | sudo -u postgres psql -q -h "$work" -d postgres
    sudo -u postgres psql -h "$work" -d miniflux -c '\dt'
    ```

    To test a backup, stop here and skip to step 4.

3. Replace the live database. This discards what is in it now, so stop its
   service and keep a copy first.

    ```bash
    systemctl stop miniflux.service
    sudo -u postgres pg_dump -C miniflux > "$work/before-restore.sql"
    sudo -u postgres dropdb miniflux
    sudo -u postgres pg_dump -h "$work" -C miniflux | sudo -u postgres psql -q -v ON_ERROR_STOP=1 -d postgres
    systemctl start miniflux.service
    ```

4. Once the result is good, stop the scratch cluster and delete it.

    ```bash
    sudo -u postgres pg_ctl -D "$work/data" stop
    cd / && rm -r "$work"
    ```

## Restoring a SQLite database

In a snapshot these are at `/var/backup/<name>/<name>.db`, not the path the
service uses. The rest of the service's directory is at its usual path.

| Name          | Unit                         | Live database                             |
| ------------- | ---------------------------- | ----------------------------------------- |
| `autobrr`     | `autobrr.service`            | `/var/lib/private/autobrr/autobrr.db`     |
| `bazarr`      | `podman-bazarr.service`      | `/srv/arr/bazarr/db/bazarr.db`            |
| `cleanuparr`  | `podman-cleanuparr.service`  | `/srv/arr/cleanuparr/cleanuparr.db`       |
| `jellyfin`    | `jellyfin.service`           | `/var/lib/jellyfin/data/jellyfin.db`      |
| `kavita`      | `kavita.service`             | `/var/lib/kavita/config/kavita.db`        |
| `maintainerr` | `podman-maintainerr.service` | `/srv/arr/maintainerr/maintainerr.sqlite` |
| `prowlarr`    | `podman-prowlarr.service`    | `/srv/arr/prowlarr/prowlarr.db`           |
| `radarr`      | `podman-radarr.service`      | `/srv/arr/radarr/radarr.db`               |
| `seerr`       | `podman-seerr.service`       | `/srv/arr/seerr/db/db.sqlite3`            |
| `sonarr`      | `podman-sonarr.service`      | `/srv/arr/sonarr/sonarr.db`               |

As root on homelab01, with autobrr as the example:

1. Fetch the copy and check it. `restic-onedrive` is the same command for the
   offsite repo.

    ```bash
    name=autobrr
    unit=autobrr.service
    live=/var/lib/private/autobrr/autobrr.db

    restic-cross-server snapshots
    work=$(mktemp -d /var/tmp/sqlite-restore.XXXXXX)
    restic-cross-server restore <snapshot> --target "$work" --include "/var/backup/$name"
    ls -l "$work/var/backup/$name"
    sqlite3 "$work/var/backup/$name/$name.db" 'PRAGMA integrity_check'
    ```

    If there is only a `$name.prev.db`, that night's copy failed and this is the
    last good one: its date says how old, and it goes in place of `$name.db`
    below. Snapshots from before these copies hold the live path instead, copied
    while in use, so do not skip the check. autobrr's oldest hold only the
    `/var/lib/autobrr` symlink, and no data.

2. Replace the live database. This discards what is in it now, so the old one is
   moved aside, along with its `-wal` file: SQLite would apply that to the
   restored database.

    ```bash
    systemctl stop "$unit"
    mkdir "$work/replaced"
    for file in "$live" "$live-wal" "$live-shm" "$live-journal"; do
      if [ -e "$file" ]; then mv -t "$work/replaced" "$file"; fi
    done
    cp "$work/var/backup/$name/$name.db" "$live"
    chown --reference="$(dirname "$live")" "$live"
    systemctl start "$unit"
    ```

3. Once the service shows its data again, `rm -r "$work"`.

## Snapshots that outlive the retention policy

restic applies the retention policy separately to each distinct set of backed
up paths. Changing a host's paths therefore starts a new group, and the last
snapshots of the old group are kept until someone removes them:

```bash
restic-cross-server snapshots --group-by host,paths
restic-cross-server forget --dry-run <snapshot>...
```

Once the new group holds enough history, repeat the second command with
`--prune` in place of `--dry-run`, and do the same for `restic-onedrive`.
