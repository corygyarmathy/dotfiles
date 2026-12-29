# modules/services/backup-restore-test.nix
#
# Weekly restore test of each backup repository (#587)
#
# A backup job succeeds whatever it saved. This restores what a service would
# need from the newest snapshot, and asks the service's own check whether it
# is usable.
#
# The module that runs a service declares its test beside its other settings:
#
#   cg.service.backup.restoreTests.<name> = {
#     paths = [ "/var/backup/<name>/<name>.db" ];
#     script = "...";
#   };
#
# One service per repository runs every test. It restores as root, which holds
# the repository's credentials, into a scratch directory on disk. The script
# then runs as an unprivileged user in a sandbox that holds the scratch
# directory and the Nix store and nothing else: no network, and no sockets of
# the live services.
#
# A failed test is reported by its metrics, not by the unit failing. The next
# test is a week away, and every deploy exits non-zero while any unit is
# failed.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.backup;
  inherit (lib) mkOption types;

  testNames = lib.attrNames cfg.restoreTests;
  user = "restic-restore-test";

  # The nightly jobs are a day apart, as for ResticBackupStale.
  maxSnapshotAgeHours = 26;

  metricsDir = "/var/lib/prometheus-node-exporter";
  metricsFile = job: test: "${metricsDir}/restic_restore_test_${job}.${test}.prom";
  metricsFiles = lib.concatMap (job: map (metricsFile job) testNames) (
    lib.attrNames cfg.repositories
  );

  # $1 job, $2 test, $3 time of the last run, $4 whether it passed; without $4
  # the test has never run.
  writeMetrics = pkgs.writeShellScript "restic-restore-test-metrics" ''
    set -eu
    PATH=${lib.makeBinPath [ pkgs.coreutils ]}
    umask 0022

    file="${metricsDir}/restic_restore_test_$1.$2.prom"
    labels="restic_job=\"$1\",test=\"$2\",host=\"${config.networking.hostName}\""

    mkdir -p ${metricsDir}
    {
      echo "# HELP restic_restore_test_last_run_timestamp_seconds Unix timestamp of the last restore test, 0 if it has never run"
      echo "# TYPE restic_restore_test_last_run_timestamp_seconds gauge"
      echo "restic_restore_test_last_run_timestamp_seconds{$labels} $3"
      if [ $# -eq 4 ]; then
        echo "# HELP restic_restore_test_success Whether the last restore test passed (1=passed, 0=failed)"
        echo "# TYPE restic_restore_test_success gauge"
        echo "restic_restore_test_success{$labels} $4"
      fi
    } > "$file.tmp"
    # node_exporter must never read a half-written file.
    mv "$file.tmp" "$file"
  '';

  # $1 snapshot, $2 scratch directory, $3 the test's script, then its paths.
  restoreAndCheck = pkgs.writeShellScript "restic-restore-and-check" ''
    set -euo pipefail
    snapshot=$1
    work=$2
    script=$3
    shift 3

    include=()
    for path in "$@"; do
      include+=(--include "$path")
    done
    mkdir "$work"
    restic restore "$snapshot" --target "$work" "''${include[@]}"

    # restic succeeds when a path is not in the snapshot, and restores a
    # symlink as a symlink. find does not follow one, so neither counts.
    for path in "$@"; do
      if [ -z "$(find "$work$path" -type f -size +0 -print -quit)" ]; then
        echo "$path has no data in the snapshot" >&2
        exit 1
      fi
    done

    chown -R --no-dereference ${user}:${user} "$work"

    # The sandbox has its own process namespace, so whatever the script leaves
    # running ends with it. /bin/sh is for programs that call system(). bwrap
    # makes a missing parent directory readable only by root, hence --dir.
    exec bwrap \
      --unshare-net --unshare-pid --unshare-ipc --unshare-uts \
      --die-with-parent --new-session \
      --clearenv \
      --setenv PATH ${
        lib.makeBinPath [
          pkgs.coreutils
          pkgs.gnugrep
        ]
      } \
      --setenv LOCALE_ARCHIVE ${config.i18n.glibcLocales}/lib/locale/locale-archive \
      --perms 0755 --dir /nix --perms 0755 --dir /etc --perms 0755 --dir /bin \
      --ro-bind /nix/store /nix/store \
      --ro-bind /etc/passwd /etc/passwd \
      --ro-bind /etc/group /etc/group \
      --symlink ${pkgs.runtimeShell} /bin/sh \
      --proc /proc \
      --dev /dev \
      --perms 1777 --tmpfs /tmp \
      --bind "$work" /scratch --chdir /scratch \
      --cap-add CAP_SETUID --cap-add CAP_SETGID \
      ${pkgs.util-linux}/bin/setpriv --reuid ${user} --regid ${user} --clear-groups "$script"
  '';

  runTests =
    job:
    pkgs.writeShellScript "restic-restore-test-${job}" ''
      # Not -e: each test is judged by itself.
      set -u

      # What a run cut off by a power failure left behind.
      find "$STATE_DIRECTORY" -mindepth 1 -delete

      # Stops here on any problem: ExecStopPost reports a test that did not
      # pass as failed.
      if ! snapshot="$(restic snapshots --json --host ${config.networking.hostName} latest)"; then
        echo "could not read the repository" >&2
        exit 0
      fi
      id="$(jq -r '.[0].id // empty' <<< "$snapshot")"
      if [ -z "$id" ]; then
        echo "the repository has no snapshot of this host" >&2
        exit 0
      fi
      time="$(jq -r '.[0].time' <<< "$snapshot")"
      echo "newest snapshot: $id from $time"
      # A good restore of an old snapshot is not a pass.
      if (( $(date +%s) - $(date -d "$time" +%s) > ${toString maxSnapshotAgeHours} * 3600 )); then
        echo "the newest snapshot is over ${toString maxSnapshotAgeHours} hours old" >&2
        exit 0
      fi

      ${lib.concatStrings (
        lib.mapAttrsToList (name: test: ''
          echo "${name}: testing"
          if ${restoreAndCheck} "$id" "$STATE_DIRECTORY/${name}" ${pkgs.writeShellScript "restore-test-${name}" ''
            set -euo pipefail
            ${test.script}
          ''} ${lib.escapeShellArgs test.paths}; then
            echo "${name}: passed"
            touch "$RUNTIME_DIRECTORY/${name}.passed"
          else
            echo "${name}: FAILED" >&2
          fi
        '') cfg.restoreTests
      )}
    '';

  # Runs after a failure or a timeout too.
  finish =
    job:
    pkgs.writeShellScript "restic-restore-test-finish-${job}" ''
      set -u
      now="$(date +%s)"
      for test in ${lib.escapeShellArgs testNames}; do
        passed=0
        if [ -e "$RUNTIME_DIRECTORY/$test.passed" ]; then
          passed=1
        fi
        ${writeMetrics} ${job} "$test" "$now" "$passed"
      done

      find "$STATE_DIRECTORY" -mindepth 1 -delete
    '';

  hasPostgresql = config.services.postgresql.enable;
  postgresqlDumps = config.services.postgresqlBackup.location;

  # As docs/runbooks/backups.md restores one, into a scratch cluster.
  postgresqlTest = ''
    PATH=${config.services.postgresql.finalPackage}/bin:$PATH
    export PGHOST=/scratch PGUSER=postgres

    # The last good dump, when that night's failed. How old it is allowed to
    # be is for PostgresqlDumpStale.
    dump=.${postgresqlDumps}/all.sql
    if [ ! -e "$dump" ]; then
      dump=.${postgresqlDumps}/all.prev.sql
    fi

    initdb --username=postgres --encoding=UTF8 --locale=C ./data > ./initdb.log
    pg_ctl -D ./data -w -l ./server.log \
      -o "-c listen_addresses= -c unix_socket_directories=/scratch -c fsync=off" start

    # The last thing pg_dumpall writes. psql loads a dump cut short between two
    # statements without an error.
    if ! tail -n 10 "$dump" | grep -qx -e '-- PostgreSQL database cluster dump complete'; then
      echo "PostgreSQL dump cut short" >&2
      exit 1
    fi
    psql -q -d postgres < "$dump" > /dev/null 2> ./errors.log
    # The dump creates every role, and initdb has made this one.
    if grep 'ERROR:' ./errors.log | grep -v 'role "postgres" already exists' >&2; then
      echo "the dump did not load cleanly" >&2
      exit 1
    fi
  ''
  + lib.concatStrings (
    lib.mapAttrsToList (database: table: ''
      if [ "$(psql -d ${database} -tAc 'SELECT EXISTS (SELECT 1 FROM ${table})')" != t ]; then
        echo "${table} in ${database} has no rows" >&2
        exit 1
      fi
    '') cfg.postgresqlTables
  );

  sqliteTest = name: tables: {
    paths = [ "/var/backup/${name}/${name}.db" ];
    script = ''
      query() {
        ${lib.getExe pkgs.sqlite} ./var/backup/${name}/${name}.db "$1"
      }

      result="$(query 'PRAGMA integrity_check')" || true
      if [ "$result" != ok ]; then
        echo "integrity_check: $result" >&2
        exit 1
      fi

      for table in ${lib.escapeShellArgs tables}; do
        if [ "$(query "SELECT EXISTS (SELECT 1 FROM \"$table\")")" != 1 ]; then
          echo "$table has no rows" >&2
          exit 1
        fi
      done
    '';
  };

  covers = root: path: path == root || lib.hasPrefix "${lib.removeSuffix "/" root}/" path;
  uncoveredPaths = lib.concatMap (
    job:
    lib.filter (path: !lib.any (root: covers root path) config.services.restic.backups.${job}.paths) (
      lib.concatMap (test: test.paths) (lib.attrValues cfg.restoreTests)
    )
  ) (lib.attrNames cfg.repositories);
in
{
  imports = [ ./backup.nix ];

  options.cg.service.backup = {
    restoreTests = mkOption {
      default = { };
      description = ''
        What to restore from each repository every week, and how to tell that
        it is usable. A host with none runs no restore test.
      '';
      type = types.attrsOf (
        types.submodule {
          options = {
            paths = mkOption {
              type = types.nonEmptyListOf types.str;
              description = ''
                Paths to restore. Each must hold at least one file that is not
                empty.
              '';
            };
            script = mkOption {
              type = types.lines;
              description = ''
                Bash that fails if the restored data is not usable. It runs in
                the scratch directory, where `/var/backup/x` is
                `./var/backup/x`, with no network and none of the host's files
                but the Nix store.
              '';
            };
          };
        }
      );
    };

    postgresqlTables = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = ''
        For each PostgreSQL database, a table that has rows whenever the
        service is in use. The `postgresql` restore test loads the dump and
        checks them. Set by the module that runs the service.
      '';
      example = {
        miniflux = "feeds";
      };
    };

    sqliteTables = mkOption {
      type = types.attrsOf (types.nonEmptyListOf types.str);
      default = { };
      description = ''
        For each of `sqliteDatabases` that has a restore test, the tables that
        have rows whenever the service is in use. The test of that name checks
        the copy's integrity and these. Set by the module that runs the
        service.
      '';
      example = {
        autobrr = [ "filter" ];
      };
    };
  };
  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        cg.service.backup.restoreTests = lib.mkMerge [
          (lib.mkIf (hasPostgresql && cfg.postgresqlTables != { }) {
            postgresql = {
              paths = [ postgresqlDumps ];
              script = postgresqlTest;
            };
          })
          (lib.mapAttrs sqliteTest cfg.sqliteTables)
        ];

        assertions = [
          {
            assertion = uncoveredPaths == [ ];
            message = ''
              cg.service.backup.restoreTests restores a path that no backup job saves: ${lib.concatStringsSep ", " (lib.unique uncoveredPaths)}
            '';
          }
        ];

        # On activation, so that a test whose timer never fires reports 0
        # instead of nothing. Also drops the results of a test or repository
        # that is gone, which would only get older.
        system.activationScripts.resticRestoreTestMetrics = ''
          for f in ${metricsDir}/restic_restore_test_*.prom; do
            case " ${toString metricsFiles} " in
              *" $f "*) ;;
              *) rm -f "$f" ;;
            esac
          done
        ''
        + lib.concatMapStrings (
          job:
          lib.concatMapStrings (test: ''
            [ -e ${metricsFile job test} ] || ${writeMetrics} ${job} ${test} 0
          '') testNames
        ) (lib.attrNames cfg.repositories);
      }

      (lib.mkIf (cfg.restoreTests != { }) {
        users.users.${user} = {
          isSystemUser = true;
          group = user;
          description = "Runs the checks of the restic restore test";
        };
        users.groups.${user} = { };

        systemd.services = lib.mapAttrs' (
          job: _:
          let
            backupUnit = "restic-backups-${job}";
            inherit (config.services.restic.backups.${job}) environmentFile;
          in
          lib.nameValuePair "restic-restore-test-${job}" {
            description = "Test that the ${job} backup restores";
            # After a night without power both timers are due at once, and the
            # backup has to come first.
            after = [
              "network-online.target"
              "${backupUnit}.service"
            ];
            wants = [ "network-online.target" ];
            restartIfChanged = false;

            # The repository and its credentials, as the backup job has them.
            environment = lib.filterAttrs (
              name: _: lib.hasPrefix "RESTIC_" name || lib.hasPrefix "RCLONE_" name
            ) config.systemd.services.${backupUnit}.environment;
            path = [
              config.programs.ssh.package
              config.services.restic.backups.${job}.package
              pkgs.bubblewrap
              pkgs.jq
            ];

            serviceConfig = {
              Type = "oneshot";
              ExecStart = runTests job;
              ExecStopPost = finish job;
              # A oneshot has no start timeout by default. Long enough to
              # download from offsite.
              TimeoutStartSec = "2h";
              # Sets HOME, where rclone and ssh look for their configuration.
              User = "root";
              RuntimeDirectory = "restic-restore-test-${job}";
              # On disk: a restored database may not fit in memory.
              StateDirectory = "restic-restore-test-${job}";
              StateDirectoryMode = "0700";
              CacheDirectory = backupUnit;
              CacheDirectoryMode = "0700";
              PrivateTmp = true;
            }
            // lib.optionalAttrs (environmentFile != null) {
              EnvironmentFile = environmentFile;
            };
          }
        ) cfg.repositories;

        systemd.timers = lib.mapAttrs' (
          job: repo:
          lib.nameValuePair "restic-restore-test-${job}" {
            description = "Timer for the restore test of the ${job} backup";
            wantedBy = [ "timers.target" ];
            timerConfig = {
              OnCalendar = repo.restoreTestSchedule;
              Persistent = true;
            };
          }
        ) cfg.repositories;
      })
    ]
  );
}
