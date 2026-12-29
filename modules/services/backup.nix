# modules/services/backup.nix
#
# Restic backup with multiple repository targets
#
# Each host specifies which paths to back up. The module creates a
# separate restic backup job for each configured repository, enabling
# 3-2-1 backup strategies (local cross-server + offsite cloud).
#
# Restic handles:
# - Encryption (using password from sops)
# - Deduplication (only changed blocks uploaded)
# - Versioning (configurable retention policy)
#
# On a host that runs PostgreSQL, every job dumps the cluster first and backs
# up the dump instead of the live data directory, which is not restorable when
# copied from under a running server. The host lists neither path.
#
# A SQLite database is the same problem in one file. A service that has one
# names it in `sqliteDatabases`, and every job backs up a fresh copy of it
# instead of the live file.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.backup;
  inherit (lib)
    mkIf
    mkEnableOption
    mkOption
    types
    mapAttrs
    mapAttrsToList
    any
    hasPrefix
    filterAttrs
    ;

  # Check if any configured repository uses rclone
  hasRcloneRepo = any (repo: hasPrefix "rclone:" repo.repository) (
    mapAttrsToList (_: v: v) cfg.repositories
  );

  hasSftpRepo = any (repo: hasPrefix "sftp:" repo.repository) (
    mapAttrsToList (_: v: v) cfg.repositories
  );

  # The fleet's servers - the only SFTP backup targets. Not "every host with
  # an address": rpi01 has one so that it resolves by name, and is never
  # handed the backup key.
  fleetAddresses = mapAttrsToList (_: host: host.address) (
    filterAttrs (_: host: host.kind == "server") config.cg.fleet.hosts
  );

  s3Repos = filterAttrs (_: repo: repo.s3 != null) cfg.repositories;
  s3EnvironmentName = name: "backup-${name}-env";

  hasPostgresql = config.services.postgresql.enable;
  postgresqlDumps = config.services.postgresqlBackup.location;

  sqliteCopies = name: "/var/backup/${name}";

  # The old copy is renamed before the new one starts, not after it fails:
  # however a run ends, nothing but a finished copy has the plain name.
  sqliteCopyScript =
    name: database:
    pkgs.writeShellScript "backup-sqlite-${name}" ''
      set -eu
      PATH=${
        lib.makeBinPath [
          pkgs.coreutils
          pkgs.sqlite
        ]
      }
      umask 0077

      mkdir -p ${sqliteCopies name}
      cd ${sqliteCopies name}
      rm -f ${name}.in-progress.db*
      if [ -e ${name}.db ]; then
        mv -f ${name}.db ${name}.prev.db
      fi

      # sqlite3 would create a missing database, and copy it.
      if [ ! -f ${lib.escapeShellArg database} ]; then
        echo ${lib.escapeShellArg "${database} does not exist"} >&2
        exit 1
      fi
      # Inside one read transaction. `.backup` alone starts again whenever the
      # service writes, so it never finishes while the service is busy.
      sqlite3 -bail -cmd '.timeout 30000' ${lib.escapeShellArg database} \
        'BEGIN' 'SELECT count(*) FROM sqlite_master' '.backup ${name}.in-progress.db' > /dev/null

      mv ${name}.in-progress.db ${name}.db
      rm -f ${name}.prev.db
    '';

  # What each job starts, and waits for, before it reads anything.
  copyUnits =
    lib.optional hasPostgresql "postgresqlBackup.service"
    ++ map (name: "backup-sqlite-${name}.service") (lib.attrNames cfg.sqliteDatabases);

  # A DynamicUser service's /var/lib/<name> is a symlink into /var/lib/private.
  # Restic stores a symlink as a symlink, so backing up that path succeeds and
  # saves no data.
  dynamicStateLinks = lib.concatMap (
    service:
    let
      inherit (service) serviceConfig;
      directories = lib.concatMap (lib.splitString " ") (
        lib.toList (serviceConfig.StateDirectory or [ ])
      );
    in
    lib.optionals ((serviceConfig.DynamicUser or false) == true) (
      map (directory: "/var/lib/${directory}") directories
    )
  ) (lib.attrValues config.systemd.services);

  symlinkedPaths = lib.intersectLists dynamicStateLinks (map (lib.removeSuffix "/") cfg.paths);

  # Submodule type for individual repository targets
  repositoryModule = types.submodule {
    options = {
      repository = mkOption {
        type = types.str;
        description = ''
          Restic repository URL. Supports any restic backend:
          - sftp:user@host:/path (cross-server via SSH)
          - rclone:remote:path (cloud via rclone)
          - /local/path (local directory)
          - rest:http://host:port/ (restic REST server)
          - s3:https://host/bucket/path (S3, with `s3` below)
        '';
        example = "sftp:coryg@10.20.2.130:/srv/backups/homelab01";
      };

      passwordSecret = mkOption {
        type = types.str;
        default = "backups/restic/password";
        description = "Name of the sops secret holding this repo's restic password.";
      };

      initialize = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Create the repository when there is none. Turn off where a missing
          repository means that something removed it: the job then fails,
          instead of starting an empty one and reporting success. Create it
          once by hand, with `restic-<name> init`.
        '';
      };

      s3 = mkOption {
        default = null;
        description = "Credentials for an `s3:` repository. Null for any other backend.";
        type = types.nullOr (
          types.submodule {
            options = {
              region = mkOption {
                type = types.str;
                description = "Region the requests are signed for.";
                example = "us-west-004";
              };
              keyIdSecret = mkOption {
                type = types.str;
                description = "Name of the sops secret holding the access key ID.";
              };
              secretKeySecret = mkOption {
                type = types.str;
                description = "Name of the sops secret holding the secret access key.";
              };
            };
          }
        );
      };

      schedule = mkOption {
        type = types.str;
        default = cfg.schedule;
        description = "Time to run daily backup for this repo (24h format). Defaults to the global schedule.";
      };

      restoreTestSchedule = mkOption {
        type = types.str;
        default = "Sat 11:00";
        description = ''
          When to run the weekly restore test of this repo (systemd OnCalendar
          format). See backup-restore-test.nix.
        '';
      };

      retention = {
        daily = mkOption {
          type = types.int;
          default = cfg.retention.daily;
          description = "Number of daily backups to keep. Defaults to global retention.";
        };
        weekly = mkOption {
          type = types.int;
          default = cfg.retention.weekly;
          description = "Number of weekly backups to keep. Defaults to global retention.";
        };
        monthly = mkOption {
          type = types.int;
          default = cfg.retention.monthly;
          description = "Number of monthly backups to keep. Defaults to global retention.";
        };
      };
    };
  };

  # Script that writes backup metrics for Prometheus node_exporter textfile collector
  #
  # `restic_job`, not `job`: Prometheus sets `job` to the scrape job and moves a
  # scraped one aside to `exported_job`.
  backupMetricsScript =
    name:
    pkgs.writeShellScript "restic-backup-metrics-${name}" ''
        METRICS_DIR="/var/lib/prometheus-node-exporter"
        METRICS_FILE="$METRICS_DIR/restic_backup_${name}.prom"
        mkdir -p "$METRICS_DIR"

        # SERVICE_RESULT is set by systemd for ExecStopPost commands
        if [ "$SERVICE_RESULT" = "success" ]; then
          SUCCESS=1
        else
          SUCCESS=0
        fi

        cat > "$METRICS_FILE" <<EOF
      # HELP restic_backup_last_run_timestamp_seconds Unix timestamp of last backup completion
      # TYPE restic_backup_last_run_timestamp_seconds gauge
      restic_backup_last_run_timestamp_seconds{restic_job="${name}",host="${config.networking.hostName}"} $(date +%s)
      # HELP restic_backup_last_run_success Whether the last backup succeeded (1=success, 0=failure)
      # TYPE restic_backup_last_run_success gauge
      restic_backup_last_run_success{restic_job="${name}",host="${config.networking.hostName}"} $SUCCESS
      EOF

        # The file above has already replaced last night's count, so without a
        # new one there is none. Only after a success: a job that stopped before
        # `forget` holds more than the retention policy keeps, and the next good
        # one would look like a loss.
        #
        # A failure here must not fail the job, and nor must a hang: systemd
        # allows this script 90 seconds.
        [ "$SUCCESS" = 1 ] || exit 0
        if snapshots="$(
          set -o pipefail
          ${pkgs.coreutils}/bin/timeout --kill-after=10 60 \
            ${lib.getExe config.services.restic.backups.${name}.package} snapshots --no-lock --json \
            --host ${config.networking.hostName} |
            ${lib.getExe pkgs.jq} -e 'length | select(. > 0)'
        )"; then
          cat >> "$METRICS_FILE" <<EOF
      # HELP restic_backup_snapshots Number of this host's snapshots in the repository after the last successful backup
      # TYPE restic_backup_snapshots gauge
      restic_backup_snapshots{restic_job="${name}",host="${config.networking.hostName}"} $snapshots
      EOF
        else
          echo "could not count the snapshots; the backup itself succeeded" >&2
        fi
        exit 0
    '';

  postgresqlMetricsFile = "/var/lib/prometheus-node-exporter/postgresql_dump.prom";

  # Read from the dumps themselves, so nothing has to remember the time across
  # a failed or skipped run. A run moves the last good dump to `.prev` before it
  # starts, and leaves it there if it fails. 0 when there is no good dump.
  postgresqlMetricsScript = pkgs.writeShellScript "postgresql-dump-metrics" ''
    set -eu
    PATH=${lib.makeBinPath [ pkgs.coreutils ]}

    mkdir -p ${builtins.dirOf postgresqlMetricsFile}
    last="$(stat -c %Y ${postgresqlDumps}/all.sql* ${postgresqlDumps}/all.prev.sql* 2>/dev/null | sort -n | tail -n 1)"

    # node_exporter must never read a half-written file.
    cat > ${postgresqlMetricsFile}.tmp <<EOF
    # HELP postgresql_dump_last_success_timestamp_seconds Unix timestamp of the last good PostgreSQL dump, 0 if there is none
    # TYPE postgresql_dump_last_success_timestamp_seconds gauge
    postgresql_dump_last_success_timestamp_seconds{host="${config.networking.hostName}"} ''${last:-0}
    EOF
    mv ${postgresqlMetricsFile}.tmp ${postgresqlMetricsFile}
  '';
in
{
  # Reads config.cg.fleet, so it declares it - see modules/nixos/fleet.nix.
  imports = [ ../nixos/fleet.nix ];

  options.cg.service.backup = {
    enable = mkEnableOption "Restic backup to defined repositories";

    paths = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Paths to back up on this host (shared across all repositories)";
      example = [
        "/srv/arr"
        "/var/lib/jellyfin"
      ];
    };

    exclude = mkOption {
      type = types.listOf types.str;
      default = [
        # Logs - can be regenerated, often large
        "*.log"
        "**/logs/**"
        "**/log/**"

        # Caches - can be regenerated
        "**/cache/**"
        "**/Cache/**"
        "**/.cache/**"

        # Temporary files
        "*.tmp"
        "*.temp"
        "**/tmp/**"

        # Lock files
        "*.lock"
        "**/*.lock"
      ];
      description = "Patterns to exclude from backup";
    };

    extraExclude = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Additional exclude patterns (added to default excluded)";
    };

    sqliteDatabases = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = ''
        SQLite databases to back up as a consistent copy. Each job copies them
        to /var/backup/<name>/<name>.db first and backs that up; the live
        files are excluded. If a copy fails its unit fails, the job still
        runs, and the last good copy is carried as <name>.prev.db.

        Set by the module that runs the service, beside its other settings.
      '';
      example = {
        autobrr = "/var/lib/private/autobrr/autobrr.db";
      };
    };

    schedule = mkOption {
      type = types.str;
      default = "03:00";
      description = "Time to run daily backups (24h format)";
    };

    retention = {
      daily = mkOption {
        type = types.int;
        default = 7;
        description = "Number of daily backups to keep";
      };
      weekly = mkOption {
        type = types.int;
        default = 4;
        description = "Number of weekly backups to keep";
      };
      monthly = mkOption {
        type = types.int;
        default = 3;
        description = "Number of monthly backups to keep";
      };
    };

    repositories = mkOption {
      type = types.attrsOf repositoryModule;
      default = { };
      description = ''
        Named backup repositories. Each entry creates a separate restic
        backup job targeting that repository. All jobs back up the same
        paths with the same excludes.
      '';
      example = {
        cross-server = {
          repository = "sftp:coryg@10.20.2.130:/srv/backups/homelab01";
          schedule = "02:30";
        };
        onedrive = {
          repository = "rclone:onedrive:backups/homelab/homelab01";
          schedule = "03:00";
        };
      };
    };

    incomingPath = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        Local path where this host receives backups from other hosts.
        The module creates this directory with correct permissions.
        Set to null if this host doesn't receive cross-server backups.
      '';
      example = "/srv/backups/homelab02";
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages =
      with pkgs;
      [ restic ]
      ++ lib.optional hasRcloneRepo rclone
      # To check a restored copy by hand.
      ++ lib.optional (cfg.sqliteDatabases != { }) sqlite;

    assertions = [
      {
        assertion = symlinkedPaths == [ ];
        message = ''
          cg.service.backup.paths lists the state symlink of a DynamicUser service, which restic would save without its contents: ${lib.concatStringsSep ", " symlinkedPaths}
          Use the real directory under /var/lib/private instead.
        '';
      }
    ]
    ++ lib.optionals hasSftpRepo [
      {
        assertion = config.cg.ssh-hardening.enable;
        message = "SFTP backup repositories require SSH hardening module to be enabled (for SSH access)";
      }
    ];

    sops.secrets = lib.mkMerge [
      (lib.genAttrs (mapAttrsToList (_: repo: repo.passwordSecret) cfg.repositories) (_: { }))
      (lib.genAttrs (lib.concatMap (repo: [
        repo.s3.keyIdSecret
        repo.s3.secretKeySecret
      ]) (lib.attrValues s3Repos)) (_: { }))
      {
        # Rclone config - only provisioned if any repo uses rclone
        "backups/rclone-config" = mkIf hasRcloneRepo {
          path = "/root/.config/rclone/rclone.conf";
          mode = "0600";
        };

        # SSH key for SFTP-based backups (restic runs as root)
        "backups/ssh/private-key" = mkIf hasSftpRepo {
          path = "/root/.ssh/id_backup";
          mode = "0600";
        };
      }
    ];

    # Read by systemd for the units and by bash for the `restic-<name>` command,
    # hence the quotes.
    sops.templates = lib.mapAttrs' (
      name: repo:
      lib.nameValuePair (s3EnvironmentName name) {
        content = ''
          AWS_ACCESS_KEY_ID='${config.sops.placeholder.${repo.s3.keyIdSecret}}'
          AWS_SECRET_ACCESS_KEY='${config.sops.placeholder.${repo.s3.secretKeySecret}}'
          AWS_DEFAULT_REGION='${repo.s3.region}'
        '';
      }
    ) s3Repos;

    # Configure root's SSH to use the backup key and accept host keys for the
    # fleet's own machines. Named one at a time rather than as a subnet glob:
    # every address here is one this flake already knows, and a glob offers the
    # backup key to whatever else happens to answer on the LAN.
    programs.ssh.extraConfig = mkIf hasSftpRepo ''
      Host ${lib.concatStringsSep " " fleetAddresses}
        IdentityFile /root/.ssh/id_backup
        StrictHostKeyChecking accept-new
    '';

    # Generate a restic backup job for each configured repository
    services.restic.backups = mapAttrs (name: repo: {
      inherit (repo) initialize;
      repository = repo.repository;
      passwordFile = config.sops.secrets.${repo.passwordSecret}.path;
      environmentFile = mkIf (repo.s3 != null) config.sops.templates.${s3EnvironmentName name}.path;

      # What to back up
      paths =
        cfg.paths
        ++ lib.optional hasPostgresql postgresqlDumps
        ++ map sqliteCopies (lib.attrNames cfg.sqliteDatabases);
      exclude =
        cfg.exclude
        ++ cfg.extraExclude
        ++ lib.optionals hasPostgresql [
          config.services.postgresql.dataDir
          # What a failed dump leaves behind.
          "${postgresqlDumps}/*.in-progress.sql*"
        ]
        ++ lib.concatLists (
          mapAttrsToList (name: database: [
            database
            "${database}-wal"
            "${database}-shm"
            "${database}-journal"
            "${sqliteCopies name}/*.in-progress.db*"
          ]) cfg.sqliteDatabases
        );

      timerConfig = {
        Persistent = true; # Run if missed (e.g., server was off)
        RandomizedDelaySec = "5m"; # Stagger backups slightly
        OnCalendar = repo.schedule;
      };

      pruneOpts = [
        "--keep-daily ${toString repo.retention.daily}"
        "--keep-weekly ${toString repo.retention.weekly}"
        "--keep-monthly ${toString repo.retention.monthly}"
      ];

      # Verify backup integrity periodically
      checkOpts = [ "--with-cache" ];

      # Backup options
      extraBackupArgs = [
        "--verbose"
        "--exclude-caches" # Exclude directories with CACHEDIR.TAG
      ];

      # Write metrics on completion
      backupCleanupCommand = "${backupMetricsScript name}";

    }) cfg.repositories;

    # No timer of its own: the jobs below pull it in, so each backup asks for a
    # fresh dump, however late that backup runs.
    services.postgresqlBackup = mkIf hasPostgresql {
      enable = true;
      # restic compresses it, and finds what has not changed since last night
      # more easily in plain text.
      compression = "none";
      startAt = [ ];
    };

    systemd.services = lib.mkMerge [
      # `wants`, not `requires`: a failed dump or copy raises
      # SystemdUnitFailed, and must not also cost the host the backup of
      # everything else. The job then carries the last good one, which the
      # failed unit keeps. If PostgreSQL itself cannot start, the dump is
      # skipped rather than failed and the alert names postgresql.service
      # instead.
      (lib.mapAttrs' (
        name: _:
        lib.nameValuePair "restic-backups-${name}" {
          wants = copyUnits;
          after = copyUnits;
        }
      ) cfg.repositories)

      (lib.mapAttrs' (
        name: database:
        lib.nameValuePair "backup-sqlite-${name}" {
          description = "Copy ${name}'s SQLite database for backup";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = sqliteCopyScript name database;
            # A oneshot has no start timeout by default, and a database that is
            # never free long enough to copy would hold up every job.
            TimeoutStartSec = "10min";
          };
        }
      ) cfg.sqliteDatabases)

      (mkIf hasPostgresql {
        # A oneshot has no start timeout by default, so a dump waiting on a
        # table lock would hold up every job without anything having failed.
        # Shorter than the gap between the nightly jobs.
        postgresqlBackup.serviceConfig.TimeoutStartSec = "15min";
        # Only reached when the dump succeeded. `+` because the dump runs as
        # postgres, which cannot write to the metrics directory.
        postgresqlBackup.serviceConfig.ExecStartPost = [
          # From when the dumps were gzipped. Kept until there is a good dump to
          # replace them, and then nothing else would remove them.
          "${pkgs.coreutils}/bin/rm -f ${postgresqlDumps}/all.sql.gz ${postgresqlDumps}/all.prev.sql.gz"
          "+${postgresqlMetricsScript}"
        ];
      })
    ];

    systemd.tmpfiles.rules = lib.optionals (cfg.incomingPath != null) [
      "d ${builtins.dirOf cfg.incomingPath} 0755 root root -"
      "d ${cfg.incomingPath} 0700 coryg users -"
    ];

    # Also on activation, so a host whose dump has never succeeded reports 0
    # instead of nothing. A host that no longer runs PostgreSQL must stop
    # reporting, or its last dump would only get older.
    system.activationScripts.postgresqlDumpMetrics =
      if hasPostgresql then "${postgresqlMetricsScript}" else "rm -f ${postgresqlMetricsFile}";

    # A renamed or removed repository leaves its old restic_backup_<name>.prom
    # behind: nothing ever runs to update or delete it once the systemd unit
    # is gone, so node_exporter keeps serving a timestamp that only gets
    # older, and ResticBackupStale eventually fires on a job that no longer
    # exists. Sweep on every activation so a rename self-heals on next deploy
    # instead of needing a manual rm.
    system.activationScripts.resticBackupMetricsCleanup = ''
      METRICS_DIR="/var/lib/prometheus-node-exporter"
      KNOWN_JOBS="${lib.concatStringsSep " " (builtins.attrNames cfg.repositories)}"
      if [ -d "$METRICS_DIR" ]; then
        for f in "$METRICS_DIR"/restic_backup_*.prom; do
          [ -e "$f" ] || continue
          job="$(basename "$f" .prom)"
          job="''${job#restic_backup_}"
          case " $KNOWN_JOBS " in
            *" $job "*) ;;
            *) rm -f "$f" ;;
          esac
        done
      fi
    '';
  };
}
