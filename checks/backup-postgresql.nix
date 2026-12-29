# checks/backup-postgresql.nix
#
# Behaviour test for how cg.service.backup handles a host running PostgreSQL
# (#420): that what reaches the restic repository is a dump that restores, and
# never the live data directory. Also that the exported time of the last good
# dump moves only when there is a new one (#582).
#
# Everything is read back out of the repository rather than from the dump
# directory, and the restore is the one docs/runbooks/backups.md documents.
{
  name = "backup-postgresql";

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        ../modules/services/backup.nix
        # backup.nix reads this for its SFTP assertion.
        ../modules/nixos/ssh-hardening.nix
        (import ./stub-secrets.nix {
          secrets."backups/restic/password" = "not-a-real-password";
        })
      ];

      networking.hostName = "backup";
      system.stateVersion = "24.11";

      services.postgresql = {
        enable = true;
        ensureDatabases = [ "app" ];
      };

      cg.service.backup = {
        enable = true;
        # Contains the data directory, so its absence from a snapshot is the
        # exclude working and not merely a path nobody listed.
        paths = [
          "/var/lib/postgresql"
          "/srv/other"
        ];
        repositories = {
          first.repository = "/srv/restic/first";
          second.repository = "/srv/restic/second";
        };
      };

      systemd.tmpfiles.rules = [
        "d /srv/restic 0700 root root -"
        "d /srv/other 0755 root root -"
        "f /srv/other/file 0644 root root - other-state"
      ];

      specialisation.without-postgresql.configuration = {
        services.postgresql.enable = lib.mkForce false;
      };
    };

  testScript =
    { nodes, ... }:
    let
      dataDir = nodes.machine.services.postgresql.dataDir;
      dumps = nodes.machine.services.postgresqlBackup.location;
    in
    ''
      DUMPS = "${dumps}"
      DATA_DIR = "${dataDir}"


      def psql(sql, db="app"):
          return machine.succeed(
              f"cd / && runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d {db} -tAc \"{sql}\""
          ).strip()


      def snapshot_files(job):
          return machine.succeed(f"restic-{job} ls latest").splitlines()


      METRICS = "/var/lib/prometheus-node-exporter/postgresql_dump.prom"


      def last_good_dump():
          # As node_exporter reads it, which is not as root.
          metrics = machine.succeed(f"runuser -u nobody -- cat {METRICS}")
          series = 'postgresql_dump_last_success_timestamp_seconds{host="backup"} '
          values = [m.removeprefix(series) for m in metrics.splitlines() if m.startswith(series)]
          assert len(values) == 1, metrics
          return int(values[0])


      machine.wait_for_unit("postgresql.target")
      psql("CREATE TABLE notes (body text)")
      psql("INSERT INTO notes VALUES ('written-before-first')")

      with subtest("the dump has no timer; only a backup starts it"):
          machine.fail("systemctl cat postgresqlBackup.timer")
          machine.fail(f"test -e {DUMPS}/all.sql")

      with subtest("a host that has never had a good dump says so"):
          assert last_good_dump() == 0

      # What the hosts hold from when the dumps were gzipped.
      OLD_DUMPS = [f"{DUMPS}/all.sql.gz", f"{DUMPS}/all.prev.sql.gz"]
      machine.succeed(*[f"runuser -u postgres -- touch -d '3 days ago' {old}" for old in OLD_DUMPS])

      with subtest("a gzipped dump is kept until there is a new one"):
          machine.succeed("systemctl stop postgresql.service")
          machine.succeed(f"mv {DATA_DIR}/global/pg_control /root/pg_control")
          machine.succeed("systemctl start restic-backups-first.service")
          files = snapshot_files("first")
          assert set(OLD_DUMPS) <= set(files), files
          machine.succeed("/run/current-system/activate")
          age = int(machine.succeed("date +%s")) - last_good_dump()
          assert 259000 < age < 260000, age
          machine.succeed(f"mv /root/pg_control {DATA_DIR}/global/pg_control")
          machine.succeed("systemctl reset-failed postgresql.service")
          machine.succeed("systemctl start postgresql.target")

      with subtest("each job takes its own dump before it reads anything"):
          before = int(machine.succeed("date +%s"))
          machine.succeed("systemctl start restic-backups-first.service")
          first_dump = last_good_dump()
          assert before <= first_dump <= int(machine.succeed("date +%s")), first_dump
          psql("INSERT INTO notes VALUES ('written-before-second')")
          machine.succeed("systemctl start restic-backups-second.service")
          assert last_good_dump() > first_dump

          first = machine.succeed(f"restic-first dump latest {DUMPS}/all.sql")
          assert "written-before-first" in first
          assert "written-before-second" not in first
          second = machine.succeed(f"restic-second dump latest {DUMPS}/all.sql")
          assert "written-before-second" in second
          leftover = [f for f in snapshot_files("first") if f.endswith(".gz")]
          assert not leftover, leftover

      with subtest("each job's metrics name it by a label the scrape leaves alone"):
          for job in ["first", "second"]:
              metrics = machine.succeed(f"cat /var/lib/prometheus-node-exporter/restic_backup_{job}.prom")
              for name in ["success", "timestamp_seconds"]:
                  series = f'restic_backup_last_run_{name}{{restic_job="{job}",host="backup"}} '
                  assert series in metrics, metrics

      with subtest("the live data directory is not in the snapshot"):
          machine.succeed(f"test -e {DATA_DIR}/PG_VERSION")
          for job in ["first", "second"]:
              files = snapshot_files(job)
              assert "/srv/other/file" in files, files
              leaked = [f for f in files if f.startswith(DATA_DIR)]
              assert not leaked, leaked

      with subtest("a dropped database comes back from the snapshot"):
          work = "/var/tmp/pg-restore"
          machine.succeed(f"mkdir -m 0700 {work}")
          machine.succeed(f"restic-second restore latest --target {work} --include {DUMPS}")
          machine.succeed(f"chown -R postgres {work}")
          machine.succeed(f"cd {work} && runuser -u postgres -- initdb -D {work}/data")
          machine.succeed(
              f"cd {work} && runuser -u postgres -- pg_ctl -D {work}/data -w -l {work}/server.log "
              f"-o '-c listen_addresses= -c unix_socket_directories={work}' start"
          )
          machine.succeed(
              f"cd {work} && runuser -u postgres -- psql -q -h {work} -d postgres < {work}{DUMPS}/all.sql"
          )

          psql("DROP DATABASE app", db="postgres")
          machine.succeed(
              f"cd {work} && set -o pipefail && runuser -u postgres -- pg_dump -h {work} -C app "
              "| runuser -u postgres -- psql -q -v ON_ERROR_STOP=1 -d postgres"
          )
          rows = psql("SELECT body FROM notes ORDER BY body").splitlines()
          assert rows == ["written-before-first", "written-before-second"], rows
          machine.succeed(f"cd {work} && runuser -u postgres -- pg_ctl -D {work}/data -w stop")

      with subtest("a hung dump is cut off, and costs nothing else its backup"):
          timeout = machine.succeed("systemctl show -P TimeoutStartUSec postgresqlBackup.service")
          assert timeout.strip() != "infinity", timeout
          # The same limit, only shorter than anyone wants to wait for here.
          dropin = "/run/systemd/system/postgresqlBackup.service.d"
          machine.succeed(
              f"mkdir -p {dropin}",
              f"printf '[Service]\\nTimeoutStartSec=20s\\n' > {dropin}/short.conf",
              "systemctl daemon-reload",
              "systemd-run --unit=locker --uid=postgres -- /run/current-system/sw/bin/psql -d app "
              "-c 'BEGIN; LOCK TABLE notes; SELECT pg_sleep(100000)'",
          )
          held = "SELECT count(*) FROM pg_locks WHERE mode = 'AccessExclusiveLock' AND granted AND relation = 'notes'::regclass"
          machine.wait_until_succeeds(
              f"cd / && runuser -u postgres -- psql -d app -tAc \"{held}\" | grep -x 1", timeout=30
          )
          machine.succeed("echo during-hang > /srv/other/file")
          good_dump = last_good_dump()

          machine.succeed("systemctl start restic-backups-first.service", timeout=300)
          machine.succeed("systemctl is-failed postgresqlBackup.service")
          other = machine.succeed("restic-first dump latest /srv/other/file")
          assert other.strip() == "during-hang", other
          assert last_good_dump() == good_dump

          psql("SELECT pg_terminate_backend(pid) FROM pg_locks WHERE mode = 'AccessExclusiveLock' AND relation = 'notes'::regclass")
          machine.succeed(f"rm -r {dropin}", "systemctl daemon-reload")
          machine.succeed("systemctl start restic-backups-first.service")
          machine.fail("systemctl is-failed postgresqlBackup.service")
          assert last_good_dump() > good_dump

      with subtest("PostgreSQL that cannot start is reported, and costs nothing else its backup"):
          machine.succeed("systemctl stop postgresql.service")
          machine.succeed(f"mv {DATA_DIR}/global/pg_control /root/pg_control")
          machine.succeed("echo during-outage > /srv/other/file")
          good_dump = last_good_dump()

          machine.succeed("systemctl start restic-backups-first.service")
          # The dump is skipped, not failed, so this is the unit that alerts.
          machine.succeed("systemctl is-failed postgresql.service")
          other = machine.succeed("restic-first dump latest /srv/other/file")
          assert other.strip() == "during-outage", other
          assert last_good_dump() == good_dump
          assert f"{DUMPS}/all.sql" in snapshot_files("first")

          machine.succeed(f"mv /root/pg_control {DATA_DIR}/global/pg_control")
          machine.succeed("systemctl reset-failed postgresql.service")
          machine.succeed("systemctl start postgresql.target")

      with subtest("a failed dump is reported, and costs nothing else its backup"):
          # Losing a database's files makes pg_dumpall fail part-way through,
          # with output already written.
          psql("CREATE DATABASE broken", db="postgres")
          oid = psql("SELECT oid FROM pg_database WHERE datname = 'broken'", db="postgres")
          machine.succeed(f"rm -r {DATA_DIR}/base/{oid}")
          machine.succeed("echo changed > /srv/other/file")

          # Twice, as both nightly jobs would: the second failure must not
          # rotate away the good dump the first one kept.
          for _ in range(2):
              machine.succeed("systemctl start restic-backups-first.service")
              machine.succeed("systemctl is-failed postgresqlBackup.service")
              assert last_good_dump() == good_dump

          machine.succeed(f"test -e {DUMPS}/all.in-progress.sql")
          files = snapshot_files("first")
          assert f"{DUMPS}/all.in-progress.sql" not in files, files
          assert f"{DUMPS}/all.sql" not in files, files
          kept = machine.succeed(f"restic-first dump latest {DUMPS}/all.prev.sql")
          assert "written-before-second" in kept
          other = machine.succeed("restic-first dump latest /srv/other/file")
          assert other.strip() == "changed", other

      with subtest("a deploy or reboot does not make an old dump look new"):
          machine.succeed(f"rm {METRICS}", "/run/current-system/activate")
          assert last_good_dump() == good_dump

      with subtest("a host that stops running PostgreSQL stops reporting a dump"):
          machine.succeed("/run/current-system/specialisation/without-postgresql/activate")
          machine.fail(f"test -e {METRICS}")
    '';
}
