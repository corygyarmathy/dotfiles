# checks/backup-service-databases.nix
#
# Behaviour test for the SQLite databases that services other than autobrr
# declare for backup: that each one reaches the snapshot as a consistent copy,
# that the rest of its directory still does too, and that a copy taken as root
# leaves nothing behind that the service cannot write to.
#
# Jellyfin and Kavita run for real, so their paths and tables are the ones
# those programs create. The others are containers and cannot run in this
# harness: a stand-in database is made where their module says it is, so this
# does not prove that the program puts it there.
{
  name = "backup-service-databases";

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        # backup.nix reads this for its SFTP assertion.
        ../modules/nixos/ssh-hardening.nix
        ../modules/services/media-stack/bazarr.nix
        ../modules/services/media-stack/cleanuparr.nix
        ../modules/services/media-stack/jellyfin.nix
        ../modules/services/media-stack/jellyfin-recordings.nix
        ../modules/services/media-stack/kavita.nix
        ../modules/services/media-stack/maintainerr.nix
        ../modules/services/media-stack/media-stack.nix
        ../modules/services/media-stack/prowlarr.nix
        ../modules/services/media-stack/radarr.nix
        ../modules/services/media-stack/seerr.nix
        ../modules/services/media-stack/sonarr.nix
        ../modules/services/nas-storage.nix
        (import ./stub-secrets.nix {
          secrets = {
            "backups/restic/password" = "not-a-real-password";
            "media-stack/kavita/token-key" =
              "not-a-real-key-but-long-enough-for-kavita-to-accept-it-as-one-0123456789-0123456789-0123456789";
          };
        })
      ];

      networking.hostName = "backup";
      system.stateVersion = "24.11";
      virtualisation = {
        memorySize = 3072;
        diskSize = 6144;
        oci-containers.containers = lib.mkForce { };
      };

      users.users.arr = {
        isSystemUser = true;
        group = "media";
        uid = 1000;
      };

      cg.service = {
        media-stack = {
          enable = true;
          user = "arr";
        };
        bazarr.enable = true;
        cleanuparr.enable = true;
        jellyfin.enable = true;
        kavita.enable = true;
        maintainerr.enable = true;
        prowlarr.enable = true;
        radarr.enable = true;
        seerr.enable = true;
        sonarr.enable = true;

        backup = {
          enable = true;
          paths = [
            "/srv/arr"
            "/var/lib/jellyfin"
            "/var/lib/kavita"
          ];
          repositories.first.repository = "/srv/restic/first";
        };
      };

      systemd.tmpfiles.rules = [ "d /srv/restic 0700 root root -" ];
    };

  testScript =
    { nodes, ... }:
    let
      backup = nodes.machine.cg.service.backup;
    in
    ''
      import json
      import os

      DATABASES = json.loads('${builtins.toJSON backup.sqliteDatabases}')
      TABLES = json.loads('${builtins.toJSON backup.sqliteTables}')
      REAL = {"jellyfin": "jellyfin", "kavita": "kavita"}
      STAND_INS = sorted(set(DATABASES) - set(REAL))


      def copy(name):
          return f"/var/backup/{name}/{name}.db"


      def as_user(user, command):
          return machine.succeed(f"cd / && runuser -u {user} -- {command}").strip()


      def owners(name):
          """The owners of a database and of whatever SQLite keeps beside it."""
          files = " ".join(DATABASES[name] + suffix for suffix in ["", "-wal", "-shm", "-journal"])
          return set(machine.succeed(f"stat -c %U $(ls -d {files} 2>/dev/null)").split())


      with subtest("the services are the ones expected"):
          assert STAND_INS == [
              "bazarr", "cleanuparr", "maintainerr", "prowlarr", "radarr", "seerr", "sonarr"
          ], STAND_INS
          assert set(TABLES) == set(DATABASES), TABLES

      with subtest("Jellyfin and Kavita create the declared database and tables"):
          for name in REAL:
              machine.wait_for_unit(f"{name}.service")
              for table in TABLES[name]:
                  machine.wait_until_succeeds(
                      f"test -s {DATABASES[name]} && sqlite3 -readonly {DATABASES[name]} 'SELECT count(*) FROM \"{table}\"'",
                      timeout=300,
                  )

      for name in STAND_INS:
          database = DATABASES[name]
          directory = os.path.dirname(database)
          # The directory itself is the module's to create, and not all are.
          machine.succeed(f"install -d -o arr -g media {directory}")
          # Prowlarr and the others use a WAL; Maintainerr does not.
          mode = "DELETE" if name == "maintainerr" else "WAL"
          sql = f"PRAGMA journal_mode={mode};" + "".join(
              f"CREATE TABLE \"{t}\" (body); INSERT INTO \"{t}\" VALUES ('{name}');" for t in TABLES[name]
          )
          machine.succeed(f"cat > /tmp/sql <<'EOF'\n{sql}\nEOF")
          machine.succeed(f"cd / && runuser -u arr -- sqlite3 {database} < /tmp/sql")

      for name, database in DATABASES.items():
          directory = os.path.dirname(database)
          # Beside the database, sharing its name, and below it.
          machine.succeed(
              f"touch {directory}/kept.xml {database}.kept",
              f"mkdir -p {directory}/below && touch {directory}/below/{os.path.basename(database)}",
          )

      with subtest("each copy is in the snapshot, and only the live database is left out"):
          # With its service stopped, so the copy is what creates and removes
          # the WAL. Jellyfin and Kavita hold theirs open.
          machine.succeed("systemctl start restic-backups-first.service")
          machine.succeed("systemctl show -P Result restic-backups-first.service | grep -x success")
          files = set(machine.succeed("restic-first ls latest").splitlines())
          for name, database in DATABASES.items():
              machine.fail(f"systemctl is-failed backup-sqlite-{name}.service")
              directory = os.path.dirname(database)
              assert copy(name) in files, name
              for kept in [
                  f"{directory}/kept.xml", f"{database}.kept", f"{directory}/below/{os.path.basename(database)}"
              ]:
                  assert kept in files, kept
              for suffix in ["", "-wal", "-shm", "-journal"]:
                  assert f"{database}{suffix}" not in files, f"{database}{suffix}"
              assert machine.succeed(f"sqlite3 {copy(name)} 'PRAGMA integrity_check'").strip() == "ok"

      with subtest("a copy leaves every file with the service"):
          for name in STAND_INS:
              assert owners(name) == {"arr"}, name
              as_user("arr", f"sqlite3 {DATABASES[name]} 'CREATE TABLE after_copy (a)'")
          for name, user in REAL.items():
              assert owners(name) == {user}, name
              machine.succeed(f"systemctl restart {name}.service")
              machine.wait_for_unit(f"{name}.service")

      with subtest("so does a copy that is killed part-way"):
          database = DATABASES["sonarr"]
          machine.succeed(
              f"systemd-run --unit=reader -- /run/current-system/sw/bin/sqlite3 {database} "
              "'BEGIN' 'SELECT count(*) FROM sqlite_master' '.shell /run/current-system/sw/bin/sleep 1000'"
          )
          machine.wait_until_succeeds(f"test -e {database}-shm", timeout=30)
          machine.succeed("systemctl kill -s KILL reader.service")
          # Still there, or this shows nothing.
          machine.succeed(f"test -e {database}-shm")
          assert owners("sonarr") == {"arr"}
          as_user("arr", f"sqlite3 {database} 'CREATE TABLE after_kill (a)'")

      with subtest("a service that never stops writing cannot hold up its copy"):
          for name in ["sonarr", "maintainerr"]:
              database = DATABASES[name]
              as_user(
                  "arr",
                  f"sqlite3 {database} 'CREATE TABLE big (b); WITH RECURSIVE c(x) AS "
                  "(SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 100000) INSERT INTO big SELECT randomblob(1000) FROM c'",
              )
              machine.succeed(
                  "cat > /tmp/writer <<'EOF'\n"
                  "while :; do echo \"INSERT INTO big VALUES ('new');\"; echo '.shell sleep 0.02'; done"
                  f" | sqlite3 -bail -cmd '.timeout 30000' {database}\n"
                  "EOF"
              )
              machine.succeed(
                  f"systemd-run --unit=writer-{name} --uid=arr --setenv=PATH=/run/current-system/sw/bin "
                  "-- /run/current-system/sw/bin/bash /tmp/writer"
              )
              rows = f"sqlite3 {database} \"SELECT count(*) FROM big WHERE b = 'new'\""
              machine.wait_until_succeeds(f"test $({rows}) -gt 5", timeout=30)
              machine.succeed(f"systemctl start backup-sqlite-{name}.service", timeout=60)
              seen = int(machine.succeed(rows))
              machine.wait_until_succeeds(f"test $({rows}) -gt {seen}", timeout=30)
              machine.succeed(f"systemctl is-active writer-{name}.service", f"systemctl stop writer-{name}.service")
              assert machine.succeed(f"sqlite3 {copy(name)} 'PRAGMA integrity_check'").strip() == "ok"
              assert int(machine.succeed(f"sqlite3 {copy(name)} 'SELECT count(*) FROM big'")) > 100000

      with subtest("the restore test passes for each"):
          machine.succeed("systemctl start restic-backups-first.service restic-restore-test-first.service")
          output = machine.succeed("journalctl -o cat -u restic-restore-test-first.service")
          for name in STAND_INS:
              assert f"{name}: passed" in output, output
          for name in REAL:
              # Neither has been set up, so its own table may be empty. Anything
              # else would be a failure to restore it.
              assert f"{name}: passed" in output or f"{TABLES[name][0]} has no rows" in output, output
    '';
}
