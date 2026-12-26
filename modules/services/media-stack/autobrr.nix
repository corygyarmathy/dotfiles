# Autobrr - Torrent Automation
# Monitors IRC announce channels and RSS feeds from private trackers,
# catching new releases in real-time and pushing them to the download
# client. Works with Sonarr/Radarr filters to grab wanted content
# seconds after it's announced, rather than waiting for RSS poll cycles.
#
# SETUP AFTER DEPLOYMENT:
# 1. Access web UI at http://hostname:7474 (or via reverse proxy)
# 2. Create admin account on first launch
# 3. Add IRC networks for your private trackers
# 4. Add indexers (your trackers)
# 5. Add download client (qBittorrent at http://10.20.2.130:8080)
# 6. Create filters linked to Sonarr/Radarr for automatic grabbing
#
# HOW IT WORKS:
# Tracker IRC channel announces release → autobrr matches against filters
# → pushes .torrent to qBittorrent → Sonarr/Radarr detect & import
#
# This runs as a native NixOS service (not a container) using DynamicUser.
# State (SQLite DB, filters, IRC config) lives at /var/lib/private/autobrr;
# /var/lib/autobrr is only a symlink to it, so back up the former. The
# database is backed up as a copy: see docs/runbooks/backups.md to restore it.
# Config is fully declarative — regenerated from Nix settings on each start.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.cg.service.autobrr;
  stack = config.cg.service.media-stack;
in
{
  # Contributes to config.cg.publish and config.cg.service.backup, so it
  # declares them - see modules/nixos/publish.nix.
  imports = [
    ../../nixos/publish.nix
    ../backup.nix
    ../backup-restore-test.nix
  ];

  options.cg.service.autobrr = {
    enable = lib.mkEnableOption "Autobrr torrent automation";

    port = lib.mkOption {
      type = lib.types.port;
      default = 7474;
      description = "Port for Autobrr web UI";
    };
  };

  config = lib.mkIf cfg.enable {
    # Published under its own name at the module's own port; whether it
    # answers from outside the LAN is the host's call.
    cg.publish.autobrr.port = cfg.port;

    cg.service.backup = {
      sqliteDatabases.autobrr = "/var/lib/private/autobrr/autobrr.db";
      # The copies autobrr makes of its own database before a migration.
      # restic keeps the history already.
      extraExclude = [ "/var/lib/private/autobrr/*.backup" ];

      restoreTests.autobrr = {
        paths = [ "/var/backup/autobrr/autobrr.db" ];
        script = ''
          query() {
            ${lib.getExe pkgs.sqlite} ./var/backup/autobrr/autobrr.db "$1"
          }

          result="$(query 'PRAGMA integrity_check')" || true
          if [ "$result" != ok ]; then
            echo "integrity_check: $result" >&2
            exit 1
          fi

          # Without either of these it announces nothing and grabs nothing.
          for table in filter indexer; do
            if [ "$(query "SELECT EXISTS (SELECT 1 FROM $table)")" != 1 ]; then
              echo "$table has no rows" >&2
              exit 1
            fi
          done
        '';
      };
    };

    # Require media-stack infrastructure
    assertions = [
      {
        assertion = stack.enable;
        message = "autobrr requires media-stack to be enabled (cg.service.media-stack.enable = true)";
      }
    ];

    # Native NixOS Autobrr service
    services.autobrr = {
      enable = true;
      openFirewall = true;
      settings = {
        host = "0.0.0.0";
        port = cfg.port;
        checkForUpdates = false;
      };
    };
  };
}
