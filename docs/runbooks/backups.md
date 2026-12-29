# Backups

Restic runs on both hosts: a cross-server repo (to the _other_ host, over
sftp), an offsite OneDrive repo via rclone, and an offsite Backblaze B2 repo
with [its own section below](#restoring-from-backblaze-b2). Schedules are 02:30
(`cross-server`), 03:00 (`onedrive`) and 05:30 (`b2`, after the upgrade and
reboot window); homelab02's MariaDB dump for Grimmory lands at 02:00 so the 02:30 snapshot captures a consistent dump. On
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
`..._last_run_timestamp_seconds`, and after a successful run
`restic_backup_snapshots`, the number of this host's snapshots in the
repository. The PostgreSQL dump has its own:
`postgresql_dump_last_success_timestamp_seconds`, 0 if there is no good dump.

Every Saturday `restic-restore-test-<job>.service` restores part of the newest
snapshot in each of homelab01's repositories (11:00 `cross-server`, 13:00
`onedrive`, 15:00 `b2`) and checks that it is usable. It restores into
`/var/lib/restic-restore-test-<job>`, which it empties afterwards, and cannot
reach the live services. Each service's module says what is tested
(`cg.service.backup.restoreTests`). homelab02 has no tests yet. The metrics are
`restic_restore_test_success` and
`restic_restore_test_last_run_timestamp_seconds`, 0 if the test has never run.

## ResticBackupFailed

**Severity:** warning · **Fires when:** the last run of a named backup job
failed. The notification names the job (`cross-server` / `onedrive` / `b2`) and host.

### Do now

- `ssh <host> systemctl status restic-backups-<job>.service`
- `journalctl -u restic-backups-<job>.service -n 100` - the tail usually says it all:
  lock contention (two jobs overlapping), network/sftp failure to the peer,
  rclone quota/auth failure for onedrive, a refused key for b2.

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
  thinking applies: each job's repo is independent of the others.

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

## ResticSnapshotsLost

**Severity:** warning · **Fires when:** a repository had, at some time in the
last 14 days, at least six fewer of this host's snapshots than in the week before
that. The retention policy alone never takes away more than two in a week.

It also fires, once, for a removal on purpose: old path sets
[pruned by hand](#snapshots-that-outlive-the-retention-policy), or a shorter
retention policy.

If nobody removed them on purpose, do not prune, and do not run the job again
until this is understood: each run prunes data that no snapshot uses.

### Do now

- Hold the nightly job, as root on the host:
  `systemctl stop restic-backups-<job>.timer`. The host's other repositories
  still get their backups. A deploy or reboot can start the timer again.
- `restic-<job> --no-lock snapshots` - which are left, and from when.
- For `b2`, go to [Files that were hidden](#files-that-were-hidden) now. It
  brings back missing snapshots, but only for 90 days after they went.

### Dig deeper

- The same command for the host's other repositories: do they still have the
  missing dates?
- `journalctl -u restic-backups-<job>.service --since -8d` - `forget` lists what
  each run removed. Snapshots missing there were removed by something else.
- Root's shell history on the host, and recent changes to
  `cg.service.backup.retention` or the host name.
- `restic_backup_snapshots` in Prometheus shows the night it fell.

### Fix

- Restore what is needed from the missing dates first, then fix the cause.
- `systemctl start restic-backups-<job>.timer`. ResticBackupStale fires if this
  is forgotten for a day.
- Nothing you do clears the alert. It resolves by itself two to three weeks
  after the drop, whether or not anyone acted, so do not read that as fixed.
  Once it is explained, silence it for 21 days in Alertmanager, for that
  `restic_job` and `host` only. Another loss in that time is not announced.

### What notices what

| Missing from the repository      | Noticed by                                                |
| -------------------------------- | --------------------------------------------------------- |
| Six or more snapshots            | This alert, after the next successful run                 |
| Fewer than six                   | Nothing                                                   |
| Index or pack files still in use | The nightly `restic check`, so ResticBackupFailed         |
| The whole repository             | ResticBackupFailed for `b2`, which is never created again |

The host counts its own snapshots. That catches mistakes and faults, not someone
who controls the host and can report any number. Listing the snapshots
[from another machine](#from-any-other-machine) is the stronger check. A night
whose count could not be read has none, and the job's log says so.

## PostgresqlDumpStale

**Severity:** warning · **Fires when:** the last good PostgreSQL dump is over
26 hours old, or there has never been one. The restic jobs can be healthy
throughout: they carry the last good dump, so only the databases in the
snapshots have stopped advancing.

### Do now

- `ssh homelab01 sudo ls -l /var/backup/postgresql` - the newest of `all.sql`
  and `all.prev.sql` is the dump the backups carry.
- `systemctl status postgresql.service postgresqlBackup.service` - PostgreSQL
  down means the dump was skipped, not failed.
- `journalctl -u postgresqlBackup.service --since -2d` - a `pg_dumpall` error,
  or a timeout after 15 minutes, usually a dump waiting on a table lock.

### Dig deeper

- ResticBackupStale firing too: the dump has no timer and only runs as part of
  a restic job, so fix that alert first.
- An `all.in-progress.sql` is what a failed dump left behind. It is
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
| `did not load cleanly`, `dump cut short` | The PostgreSQL dump is incomplete                                                                                                               |
| `has no rows`                            | It restored, but the table is empty. Expected only if the service holds nothing                                                                 |
| `snapshot is over 26 hours old`          | No backup last night: see ResticBackupStale                                                                                                     |
| `could not read the repository`          | Network or credentials: see ResticBackupFailed                                                                                                  |
| It stops part-way                        | Cut off after 2 hours. Tests that had not finished are reported as failed too                                                                   |

### Dig deeper

- Is another repository's test passing? If so, that copy is good.
- Find the last good snapshot: `restic-<job> snapshots`, then follow the restore
  section below for the service, and stop before it replaces anything.

### Fix

- Clear the cause, then
  `systemctl start restic-backups-<job>.service restic-restore-test-<job>.service`.
  The test waits for the backup. The alert resolves within minutes of a pass.

## ResticRestoreTestStale

**Severity:** warning · **Fires when:** a restore test has not run for 8 days,
or has never run in the 8 days since a deploy added it.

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

1. Fetch the dump. `restic-onedrive` and `restic-b2` are the same command for
   the offsite repos.

    ```bash
    restic-cross-server snapshots
    work=$(mktemp -d /var/tmp/pg-restore.XXXXXX)
    restic-cross-server restore <snapshot> --target "$work" --include /var/backup/postgresql
    ls -l "$work/var/backup/postgresql"
    ```

    Use `all.sql`, or `all.prev.sql` if that is the only one: that night's
    dump failed and this is the last good one. Either way, compare the file's
    date with the snapshot's. An older `all.sql` means PostgreSQL was down
    that night, and anything written since that date is not in it. Snapshots
    with neither file predate the dumps and hold a raw data directory that may
    not start. Older dumps are gzipped, as `all.sql.gz`: `gunzip` it first.

2. Load it into a scratch cluster, reachable only through a socket in `$work`.
   `role "postgres" already exists` is the one error to expect.

    ```bash
    chown -R postgres "$work"
    cd "$work"
    sudo -u postgres initdb -D "$work/data"
    sudo -u postgres pg_ctl -D "$work/data" -w -l "$work/server.log" \
      -o "-c listen_addresses= -c unix_socket_directories=$work" start
    sudo -u postgres psql -q -h "$work" -d postgres < "$work/var/backup/postgresql/all.sql"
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
| `maintainerr` | `podman-maintainerr.service` | `/srv/arr/maintainerr/maintainerr.sqlite` |
| `prowlarr`    | `podman-prowlarr.service`    | `/srv/arr/prowlarr/prowlarr.db`           |
| `radarr`      | `podman-radarr.service`      | `/srv/arr/radarr/radarr.db`               |
| `seerr`       | `podman-seerr.service`       | `/srv/arr/seerr/db/db.sqlite3`            |
| `sonarr`      | `podman-sonarr.service`      | `/srv/arr/sonarr/sonarr.db`               |

As root on homelab01, with autobrr as the example:

1. Fetch the copy and check it. `restic-onedrive` and `restic-b2` are the same
   command for the offsite repos.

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

## Restoring from Backblaze B2

Each server has its own bucket, its own key and its own restic password, all
under `backups/b2` in `secrets/<host>.yaml`. The bucket is in that host's
`cg.service.backup.repositories.b2`.

The key can add and hide files but not delete them. When restic prunes, the
files are hidden, and the bucket's lifecycle rule deletes them 90 days later.
[ADR 0017](../adr/0017-the-b2-backup-cannot-be-destroyed-from-its-server.md)
says why.

The nightly job does not create the repository. If it fails because there is
none, the files were probably hidden: go to
[Files that were hidden](#files-that-were-hidden). Run `restic-b2 init` only for
a new, empty bucket.

### On the server

`restic-b2` has the repository, password and key filled in. As root:

```bash
restic-b2 snapshots
work=$(mktemp -d /var/tmp/b2-restore.XXXXXX)
restic-b2 restore <snapshot> --target "$work" --include /srv/arr/sonarr
```

For a database, use `restic-b2` in the PostgreSQL or SQLite section above.

### From any other machine

This needs the bucket's name, a key that can read it, and the restic password,
and nothing from the server. Any machine with the user's age key can read the
last two, with `sops -d --extract '["backups"]["b2"]' secrets/<host>.yaml`.

```bash
nix shell nixpkgs#restic nixpkgs#rclone   # rclone is for the next section

bucket=<bucket>
read -r AWS_ACCESS_KEY_ID          # backups/b2/key-id
read -rs AWS_SECRET_ACCESS_KEY     # backups/b2/application-key, not shown
read -rs RESTIC_PASSWORD           # backups/b2/password, not shown
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY RESTIC_PASSWORD
export AWS_DEFAULT_REGION=us-west-004

repo=s3:https://s3.us-west-004.backblazeb2.com/$bucket/restic
restic -r "$repo" --no-lock snapshots
restic -r "$repo" --no-lock restore <snapshot> --target ./restored
```

### Files that were hidden

For a snapshot that has been pruned, or a repository that looks empty or
damaged. rclone can show the bucket as it was at an earlier time, and restic
can read it through rclone.

**This works for 90 days after a file was hidden.** After that Backblaze has
deleted it. Restore first and look for the cause afterwards.

1. Set the variables from [the section above](#from-any-other-machine), on any
   machine, then:

    ```bash
    export RCLONE_CONFIG=/dev/null RCLONE_CONFIG_B2_TYPE=s3 \
      RCLONE_CONFIG_B2_PROVIDER=Other \
      RCLONE_CONFIG_B2_ENDPOINT=https://s3.us-west-004.backblazeb2.com \
      RCLONE_CONFIG_B2_REGION=us-west-004 \
      RCLONE_CONFIG_B2_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID \
      RCLONE_CONFIG_B2_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY \
      RCLONE_CONFIG_B2_NO_CHECK_BUCKET=true
    ```

2. Choose a time before the damage, and not while a backup was running. It is
   in UTC. Try earlier times until the snapshot is listed.

    ```bash
    export RCLONE_S3_VERSION_AT=$(date -u -d '<YYYY-MM-DD HH:MM>' +%Y-%m-%dT%H:%M:%SZ)
    restic -r "rclone:b2:$bucket/restic" --no-lock --no-cache snapshots
    ```

3. Restore to a local disk. The bucket is only read, so this can be repeated.

    ```bash
    restic -r "rclone:b2:$bucket/restic" --no-lock --no-cache \
      restore <snapshot> --target ./restored
    ```

## Snapshots that outlive the retention policy

restic applies the retention policy separately to each distinct set of backed
up paths. Changing a host's paths therefore starts a new group, and the last
snapshots of the old group are kept until someone removes them:

```bash
restic-cross-server snapshots --group-by host,paths
restic-cross-server forget --dry-run <snapshot>...
```

Once the new group holds enough history, repeat the second command with
`--prune` in place of `--dry-run`, and do the same for `restic-onedrive` and
`restic-b2`. Removing six or more raises
[ResticSnapshotsLost](#resticsnapshotslost) after the next backup.
