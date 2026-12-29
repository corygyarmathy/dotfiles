# checks/backup-sqlite.nix
#
# Behaviour test for how cg.service.backup handles a SQLite database (#587):
# that what reaches the restic repository is a consistent copy taken for that
# run, and that a copy which failed is reported, costs nothing else its backup
# and leaves no older copy under the new one's name.
#
# It runs autobrr itself, because the declaration under test is the one in its
# module and the paths are the ones autobrr chooses. The restore at the end is
# the one docs/runbooks/backups.md documents.
{
  name = "backup-sqlite";

  nodes.machine = {
    imports = [
      ../modules/services/backup.nix
      # backup.nix reads this for its SFTP assertion.
      ../modules/nixos/ssh-hardening.nix
      ../modules/services/media-stack/autobrr.nix
      ../modules/services/media-stack/media-stack.nix
      ../modules/services/nas-storage.nix
      (import ./stub-secrets.nix {
        secrets."backups/restic/password" = "not-a-real-password";
      })
    ];

    networking.hostName = "backup";
    system.stateVersion = "24.11";

    cg.service.media-stack = {
      enable = true;
      user = "root";
    };
    cg.service.autobrr.enable = true;

    cg.service.backup = {
      enable = true;
      paths = [
        "/var/lib/private/autobrr"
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
  };

  testScript = ''
    STATE = "/var/lib/private/autobrr"
    LIVE = f"{STATE}/autobrr.db"
    COPIES = "/var/backup/autobrr"
    COPY = f"{COPIES}/autobrr.db"
    PREVIOUS = f"{COPIES}/autobrr.prev.db"
    UNIT = "backup-sqlite-autobrr.service"


    def add_filter(name):
        machine.succeed(f"sqlite3 -cmd '.timeout 10000' {LIVE} \"INSERT INTO filter (name) VALUES ('{name}')\"")


    def filters(database):
        return machine.succeed(f"sqlite3 {database} 'SELECT name FROM filter ORDER BY id'").split()


    def backup(job, other):
        machine.succeed(f"echo {other} > /srv/other/file")
        machine.succeed(f"systemctl start restic-backups-{job}.service")
        # Whatever happened to the copy, everything else is in the snapshot.
        assert machine.succeed(f"restic-{job} dump latest /srv/other/file").strip() == other


    def snapshot_files(job):
        return machine.succeed(f"restic-{job} ls latest").splitlines()


    def copied_filters(job, path):
        machine.succeed(f"rm -rf /tmp/copy && mkdir /tmp/copy && restic-{job} dump latest {path} > /tmp/copy/db")
        assert machine.succeed("sqlite3 /tmp/copy/db 'PRAGMA integrity_check'").strip() == "ok"
        return filters("/tmp/copy/db")


    machine.wait_for_unit("autobrr.service")
    machine.wait_for_open_port(7474)
    add_filter("before-first")

    with subtest("each job carries a copy taken for it, with what is still in the WAL"):
        # The case a plain file copy loses: autobrr holds the database open, so
        # the row is not in the main file yet.
        machine.succeed(f"test -s {LIVE}-wal")
        backup("first", "one")
        assert copied_filters("first", COPY) == ["before-first"]
        add_filter("before-second")
        backup("second", "two")
        assert copied_filters("second", COPY) == ["before-first", "before-second"]
        machine.fail(f"systemctl is-failed {UNIT}")

    with subtest("the copy is the only database in the snapshot"):
        own_copy = f"{LIVE}_sv0_2026-01-01.00-00-00.backup"
        machine.succeed(f"cp {LIVE} {own_copy}", f"touch {STATE}/kept")
        backup("first", "three")
        files = snapshot_files("first")
        assert f"{STATE}/kept" in files, files
        databases = [f for f in files if "autobrr.db" in f or "autobrr.prev" in f]
        assert databases == [COPY], databases

    with subtest("nobody else can read the copy"):
        assert machine.succeed(f"stat -c %a:%U {COPIES} {COPY}").split() == ["700:root", "600:root"]

    with subtest("a failed copy is reported, and the old one is not passed off as new"):
        machine.succeed("systemctl stop autobrr.service", f"cp -a {STATE} /root/state")
        machine.succeed(f"rm {LIVE}*", f"echo this is not a database > {LIVE}")
        # Twice, as both nightly jobs would: the second failure must not lose
        # the good copy the first one kept.
        for other in ["four", "five"]:
            backup("first", other)
            machine.succeed(f"systemctl is-failed {UNIT}")
            files = snapshot_files("first")
            assert COPY not in files, files
            assert copied_filters("first", PREVIOUS) == ["before-first", "before-second"]

    with subtest("a missing database is a failed copy, not an empty one"):
        machine.succeed(f"rm {LIVE}")
        backup("first", "six")
        machine.succeed(f"systemctl is-failed {UNIT}")
        machine.fail(f"test -e {LIVE}")
        assert COPY not in snapshot_files("first")

    with subtest("a copy has a time limit, so it cannot hold up every job"):
        timeout = machine.succeed(f"systemctl show -P TimeoutStartUSec {UNIT}").strip()
        assert timeout != "infinity", timeout

    with subtest("the next good copy clears the failure"):
        machine.succeed(f"rm -r {STATE}", f"cp -a /root/state {STATE}", "systemctl start autobrr.service")
        machine.wait_for_open_port(7474)
        backup("first", "seven")
        machine.fail(f"systemctl is-failed {UNIT}")
        assert copied_filters("first", COPY) == ["before-first", "before-second"]
        assert PREVIOUS not in snapshot_files("first")

    with subtest("a lost filter comes back from the snapshot"):
        machine.succeed(f"sqlite3 -cmd '.timeout 10000' {LIVE} 'DELETE FROM filter'")
        work = "/var/tmp/sqlite-restore"
        machine.succeed(f"mkdir -m 0700 {work}")
        machine.succeed(f"restic-first restore latest --target {work} --include {COPIES}")
        machine.succeed(
            "systemctl stop autobrr.service",
            f"mkdir {work}/replaced",
            f"for file in {LIVE} {LIVE}-wal {LIVE}-shm {LIVE}-journal; do "
            f"if [ -e $file ]; then mv -t {work}/replaced $file; fi; done",
            f"cp {work}{COPY} {LIVE}",
            f"chown --reference={STATE} {LIVE}",
            "systemctl start autobrr.service",
        )
        machine.wait_for_open_port(7474)
        assert filters(LIVE) == ["before-first", "before-second"]
        # autobrr can write to it, and not only read it.
        machine.succeed(f"test $(stat -c %u {LIVE}) = $(stat -c %u {STATE})")
  '';
}
