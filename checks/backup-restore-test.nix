# checks/backup-restore-test.nix
#
# Behaviour test for the weekly restore test (#587): that it passes a good
# backup, fails each kind of useless one, says which, and leaves nothing
# behind either way.
#
# autobrr and Miniflux run for real, so the tables their modules name are ones
# those programs create: an update that renames one fails here, and not on the
# host a week later. Wallabag is a container and cannot run in this harness.
#
# `first` uses the shared restic password. `second` has its own, and is on an S3
# server that wants credentials, so it also covers what a repository can set for
# itself (`passwordSecret`, `s3`).
#
# The `sandbox` test is this file's own. It looks at what a script can reach,
# and hangs when told to.
{
  name = "backup-restore-test";

  nodes.machine =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        ../modules/services/backup-restore-test.nix
        # backup.nix reads this for its SFTP assertion.
        ../modules/nixos/ssh-hardening.nix
        ../modules/services/media-stack/autobrr.nix
        ../modules/services/media-stack/media-stack.nix
        ../modules/services/nas-storage.nix
        ../modules/services/miniflux.nix
        (import ./stub-secrets.nix {
          secrets = {
            "backups/restic/password" = "not-a-real-password";
            "backups/second/password" = "another-password";
            "miniflux/admin-credentials" = ''
              ADMIN_USERNAME=admin
              ADMIN_PASSWORD=not-a-real-password
            '';
            "miniflux/db-password" = "not-a-real-password";
            "miniflux/media-proxy-key" = "not-a-real-key";
          };
          templates = {
            "miniflux-env" = ''
              DATABASE_URL=postgresql://miniflux:not-a-real-password@127.0.0.1/miniflux?sslmode=disable
            '';
            # What the module wrote, filled in as sops-nix would.
            "backup-second-env" =
              lib.replaceStrings
                [
                  config.sops.placeholder."backups/second/key-id"
                  config.sops.placeholder."backups/second/secret-key"
                ]
                [
                  "test-key-id"
                  "test/secret+key"
                ]
                config.sops.templates."backup-second-env".content;
          };
        })
      ];

      networking.hostName = "backup";
      system.stateVersion = "24.11";
      virtualisation.memorySize = 2048;

      cg.service.media-stack = {
        enable = true;
        user = "root";
      };
      cg.service.autobrr.enable = true;
      cg.service.miniflux.enable = true;
      # On a first boot the module sets a password for a role that this may not
      # have created yet, and Miniflux then cannot log in.
      systemd.services.miniflux-db-setup.after = [ "postgresql.target" ];

      cg.service.backup = {
        enable = true;
        paths = [ "/srv/other" ];
        repositories = {
          first.repository = "/srv/restic/first";
          second = {
            repository = "s3:http://127.0.0.1:7070/bucket/restic";
            passwordSecret = "backups/second/password";
            initialize = false;
            s3 = {
              region = "us-west-004";
              keyIdSecret = "backups/second/key-id";
              secretKeySecret = "backups/second/secret-key";
            };
            restoreTestSchedule = "Sun 13:00";
          };
        };

        restoreTests.sandbox = {
          paths = [ "/srv/other/file" ];
          script = ''
            if grep -qx hang ./srv/other/file; then
              sleep infinity
            fi
            touch ./can-write-here
            test "$(id -u)" != 0
            grep -q '^CapPrm:[[:space:]]*0*$' /proc/self/status
            # Only the loopback interface, so no network.
            test "$(tail -n +3 /proc/net/dev | grep -vc '^ *lo:' || true)" = 0
            # No secrets, no sockets, no live data.
            for path in /run /var /srv /root /home /etc/shadow; do
              if [ -e "$path" ]; then
                echo "$path is visible" >&2
                exit 1
              fi
            done
          '';
        };
      };

      systemd.tmpfiles.rules = [
        "d /srv/restic 0700 root root -"
        "d /srv/s3/bucket 0700 root root -"
        "d /srv/s3-versions 0700 root root -"
        "d /srv/other 0755 root root -"
        "f /srv/other/file 0644 root root - other-state"
      ];

      environment.systemPackages = [ pkgs.rclone ];
      systemd.services.s3-server = {
        wantedBy = [ "multi-user.target" ];
        environment = {
          ROOT_ACCESS_KEY = "test-key-id";
          ROOT_SECRET_KEY = "test/secret+key";
        };
        serviceConfig.ExecStart = "${lib.getExe pkgs.versitygw} --port 127.0.0.1:7070 --region us-west-004 posix --versioning-dir /srv/s3-versions /srv/s3";
      };

      specialisation.fewer-tests.configuration = {
        cg.service.backup.repositories = lib.mkForce {
          first.repository = "/srv/restic/first";
        };
      };
    };

  testScript = ''
    import re

    TESTS = ["autobrr", "postgresql", "sandbox"]
    METRICS = "/var/lib/prometheus-node-exporter"
    SQLITE = "/var/backup/autobrr"
    DUMPS = "/var/backup/postgresql"
    LIVE = "/var/lib/private/autobrr/autobrr.db"


    def scratch(job):
        return f"/var/lib/restic-restore-test-{job}"


    def psql(sql):
        return machine.succeed(
            f"cd / && runuser -u postgres -- psql -v ON_ERROR_STOP=1 -d miniflux -tAc \"{sql}\""
        ).strip()


    def metric(name, job, test):
        # As node_exporter reads it, which is not as root.
        text = machine.succeed(f"runuser -u nobody -- cat {METRICS}/restic_restore_test_{job}.{test}.prom")
        found = re.findall(
            rf'^restic_restore_test_{name}{{restic_job="{job}",test="{test}",host="backup"}} (\d+)$', text, re.M
        )
        assert len(found) <= 1, text
        return int(found[0]) if found else None


    def restore_test(job="first", finishes=True):
        """Runs the restore test, and returns the tests that passed and its log."""
        before = int(machine.succeed("date +%s"))
        unit = f"restic-restore-test-{job}.service"
        (machine.succeed if finishes else machine.fail)(f"systemctl start {unit}")
        for test in TESTS:
            assert metric("last_run_timestamp_seconds", job, test) >= before, test

        left = machine.succeed(f"find {scratch(job)} -mindepth 1")
        assert left == "", left
        machine.fail("pgrep -u restic-restore-test")

        invocation = machine.succeed(f"systemctl show -P InvocationID {unit}").strip()
        log = machine.succeed(f"journalctl -o cat _SYSTEMD_INVOCATION_ID={invocation}")
        return [t for t in TESTS if metric("success", job, t) == 1], log


    def backup(job="first"):
        machine.succeed(f"systemctl start restic-backups-{job}.service")


    def snapshot_as_is(*args):
        # Past the job, which would first replace what the test has damaged.
        machine.succeed(f"restic-first backup {' '.join(args)} {SQLITE} {DUMPS} /srv/other")


    # As docs/runbooks/backups.md reaches the bucket through rclone.
    RCLONE = " ".join([
        "RCLONE_CONFIG=/dev/null",
        "RCLONE_CONFIG_B2_TYPE=s3",
        "RCLONE_CONFIG_B2_PROVIDER=Other",
        "RCLONE_CONFIG_B2_ENDPOINT=http://127.0.0.1:7070",
        "RCLONE_CONFIG_B2_REGION=us-west-004",
        "RCLONE_CONFIG_B2_ACCESS_KEY_ID=test-key-id",
        "RCLONE_CONFIG_B2_SECRET_ACCESS_KEY=test/secret+key",
        "RCLONE_CONFIG_B2_NO_CHECK_BUCKET=true",
    ])

    machine.wait_for_open_port(7070)
    machine.succeed(f"{RCLONE} rclone backend versioning b2:bucket Enabled")
    machine.succeed("restic-second init")

    machine.wait_for_unit("autobrr.service")
    machine.wait_for_open_port(7474)
    machine.wait_for_unit("miniflux.service")
    machine.wait_for_open_port(8082)

    with subtest("a test that has never run says so"):
        for job in ["first", "second"]:
            for test in TESTS:
                assert metric("last_run_timestamp_seconds", job, test) == 0
                assert metric("success", job, test) is None

    with subtest("each repository has its own weekly timer"):
        for job, schedule in [("first", "Sat"), ("second", "Sun")]:
            timer = machine.succeed(f"systemctl show -P TimersCalendar restic-restore-test-{job}.timer")
            assert f"OnCalendar={schedule} " in timer, timer
            machine.succeed(f"systemctl is-active restic-restore-test-{job}.timer")

    with subtest("a service that holds nothing yet does not pass"):
        backup()
        passed, log = restore_test()
        assert passed == ["sandbox"], log
        assert "filter has no rows" in log, log
        assert "feeds in miniflux has no rows" in log, log

    machine.succeed(
        f"sqlite3 -cmd '.timeout 10000' {LIVE} \"INSERT INTO filter (name) VALUES ('f'); INSERT INTO indexer (name) VALUES ('i')\""
    )
    psql("INSERT INTO feeds (user_id, category_id, title, feed_url, site_url) SELECT user_id, id, 't', 'u', 's' FROM categories LIMIT 1")

    with subtest("a good backup passes, from each repository"):
        # What a run cut off by a power failure leaves.
        machine.succeed(f"mkdir -p {scratch('first')}/autobrr/var", f"touch {scratch('first')}/autobrr/var/left")
        for job in ["first", "second"]:
            backup(job)
            passed, log = restore_test(job)
            assert passed == TESTS, log
            # The count is read with the repository's own credentials too.
            machine.succeed(f"grep -E '^restic_backup_snapshots.* [1-9]' {METRICS}/restic_backup_{job}.prom")

    with subtest("a repository with its own password and credentials uses only those"):
        first = "restic -r /srv/restic/first --no-cache cat config"
        second = "restic -r s3:http://127.0.0.1:7070/bucket/restic --no-cache cat config"
        key = "AWS_DEFAULT_REGION=us-west-004 AWS_ACCESS_KEY_ID=test-key-id AWS_SECRET_ACCESS_KEY"
        machine.succeed(
            f"RESTIC_PASSWORD=not-a-real-password {first}",
            f"RESTIC_PASSWORD=another-password {key}=test/secret+key {second}",
        )
        # 12 is restic's exit code for a wrong password.
        for command in [
            f"RESTIC_PASSWORD=another-password {first}",
            f"RESTIC_PASSWORD=not-a-real-password {key}=test/secret+key {second}",
        ]:
            code, output = machine.execute(f"{command} 2>&1")
            assert code == 12, output
        # So the runs above passed because the credentials reached them.
        machine.fail(f"RESTIC_PASSWORD=another-password {key}=wrong timeout 60 {second}")
        for unit in ["restic-backups", "restic-restore-test"]:
            files = {
                job: machine.succeed(f"systemctl show -P EnvironmentFiles {unit}-{job}.service").strip()
                for job in ["first", "second"]
            }
            assert files["first"] == "" and "env" in files["second"], files

    with subtest("files deleted from the bucket come back as they were at an earlier time"):
        # Also the one use here of the command that reads the credentials itself.
        machine.succeed("restic-second cat config", "sleep 2")
        before = machine.succeed("date -u +%Y-%m-%dT%H:%M:%SZ").strip()
        machine.succeed("sleep 2", f"{RCLONE} rclone delete b2:bucket")
        machine.fail("restic-second cat config")
        # The nightly job reports it, and does not start a new repository.
        machine.fail("systemctl start restic-backups-second.service")
        machine.succeed(f"grep -E '^restic_backup_last_run_success.* 0$' {METRICS}/restic_backup_second.prom")
        machine.fail("restic-second cat config")
        machine.succeed("systemctl reset-failed restic-backups-second.service")
        machine.succeed(
            f"{RCLONE} RCLONE_S3_VERSION_AT={before} RESTIC_PASSWORD=another-password "
            "restic -r rclone:b2:bucket/restic --no-lock --no-cache restore latest --target /tmp/earlier"
        )
        assert machine.succeed("cat /tmp/earlier/srv/other/file").strip() == "other-state"

    with subtest("a dump kept from an earlier night is accepted"):
        machine.succeed(f"rm -f {DUMPS}/all.prev.sql", f"mv {DUMPS}/all.sql {DUMPS}/all.prev.sql")
        snapshot_as_is()
        passed, log = restore_test()
        assert passed == TESTS, log

    with subtest("a symlink saved without its data fails, and stops no other test"):
        machine.succeed(f"mv {SQLITE} /srv/moved", f"ln -s /srv/moved {SQLITE}")
        backup()
        passed, log = restore_test()
        assert passed == ["postgresql", "sandbox"], log
        assert f"{SQLITE}/autobrr.db has no data in the snapshot" in log, log
        machine.succeed(f"rm {SQLITE}", f"mv /srv/moved {SQLITE}")

    with subtest("a corrupt SQLite database fails"):
        backup()
        copy = f"{SQLITE}/autobrr.db"
        page = int(machine.succeed(f"sqlite3 {copy} \"SELECT rootpage FROM sqlite_master WHERE name = 'indexer_identifier_index'\""))
        size = int(machine.succeed(f"sqlite3 {copy} 'PRAGMA page_size'"))
        machine.succeed(f"dd if=/dev/zero of={copy} bs={size} seek={page - 1} count=1 conv=notrunc")
        snapshot_as_is()
        passed, log = restore_test()
        assert passed == ["postgresql", "sandbox"], log
        assert "integrity_check" in log, log

    with subtest("a dump cut short fails"):
        backup()
        machine.succeed(f"truncate -s -100 {DUMPS}/all.sql")
        snapshot_as_is()
        passed, log = restore_test()
        assert passed == ["autobrr", "sandbox"], log
        assert "PostgreSQL dump cut short" in log, log

    with subtest("a test that hangs is cut off, and is cleaned up after"):
        limit = machine.succeed("systemctl show -P TimeoutStartUSec restic-restore-test-first.service").strip()
        assert limit != "infinity", limit
        machine.succeed("echo hang > /srv/other/file")
        backup()
        # The same limit, only shorter than anyone wants to wait for here.
        dropin = "/run/systemd/system/restic-restore-test-first.service.d"
        machine.succeed(
            f"mkdir -p {dropin}",
            f"printf '[Service]\\nTimeoutStartSec=30s\\n' > {dropin}/short.conf",
            "systemctl daemon-reload",
        )
        passed, log = restore_test(finishes=False)
        assert passed == ["autobrr", "postgresql"], log
        machine.succeed(f"rm -r {dropin}", "systemctl daemon-reload", "echo other-state > /srv/other/file")

    with subtest("an old snapshot fails, however good it is"):
        backup()
        machine.succeed("rm -r /srv/restic/first", "restic-first init")
        snapshot_as_is("--time", "\"$(date -d '27 hours ago' '+%F %T')\"")
        passed, log = restore_test()
        assert passed == [], log
        assert "over 26 hours old" in log, log

    with subtest("a repository that cannot be read fails"):
        machine.succeed("rm -r /srv/restic/first")
        passed, log = restore_test()
        assert passed == [], log

    with subtest("a deploy keeps the results, and drops those of a repository that is gone"):
        ran = metric("last_run_timestamp_seconds", "first", "autobrr")
        machine.succeed("/run/current-system/specialisation/fewer-tests/activate")
        assert metric("last_run_timestamp_seconds", "first", "autobrr") == ran
        assert metric("success", "first", "autobrr") == 0
        machine.fail(f"ls {METRICS}/restic_restore_test_second.*")
  '';
}
