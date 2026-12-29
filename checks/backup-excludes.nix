# checks/backup-excludes.nix
#
# What each server's exclude patterns drop, and what they leave. A pattern that
# matches too much loses data with every job still green, and one that matches
# nothing only shows as a repository that keeps growing.
#
# restic itself judges them, on a made-up tree. The patterns are absolute paths
# a build cannot create, so each is moved under the build directory first.
#
# A database with a consistent copy (`sqliteDatabases`) is not listed as kept:
# the live file is left out on purpose, and checks/backup-sqlite.nix covers it.
{ pkgs, self }:
let
  inherit (pkgs) lib;

  cases = {
    homelab01 = {
      kept = [
        "/srv/arr/cleanuparr/users.db"
        "/srv/arr/sonarr/config.xml"
        "/var/lib/grafana/data/grafana.db"
        "/var/lib/hass/.storage/auth"
        "/var/lib/hass/.storage/core.config_entries"
        "/var/lib/hass/automations.yaml"
        "/var/lib/jellyfin/data/introskipper/introskipper-v2.db"
        "/var/lib/jellyfin/plugins/Moonbase/meta.json"
        "/var/lib/jellyfin/plugins/configurations/Moonbase.xml"
        "/var/lib/kavita/config/bookmarks/1/page.png"
        "/var/lib/kavita/config/covers/series1.png"
        "/var/lib/private/AdGuardHome/AdGuardHome.yaml"
        "/var/lib/private/AdGuardHome/data/stats.db"
        "/var/lib/recyclarr/config.yml"
      ];
      dropped = [
        "/srv/arr/cleanuparr/events.db"
        "/srv/arr/cleanuparr/events.db-wal"
        "/srv/arr/huntarr/huntarr.db"
        "/srv/arr/recyclarr/repositories/guide.json"
        "/srv/arr/wizarr/database.db"
        "/var/lib/grafana/plugins/grafana-lokiexplore-app/module.js"
        "/var/lib/hass/home-assistant_v2.db"
        "/var/lib/hass/home-assistant_v2.db-shm"
        "/var/lib/hass/home-assistant_v2.db-wal"
        "/var/lib/jellyfin/data/introskipper/introskipper-cache.db"
        "/var/lib/jellyfin/data/introskipper/introskipper-cache.db-wal"
        "/var/lib/kavita/config/backups/kavita_backup.zip"
        "/var/lib/private/AdGuardHome/data/querylog.json"
        "/var/lib/private/AdGuardHome/data/querylog.json.1"
      ];
    };
    homelab02 = {
      kept = [
        "/srv/arr/cross-seed/cross-seed.db"
        "/srv/arr/grimmory/data/images/1/cover.jpg"
        "/srv/arr/grimmory/db-dump/grimmory.sql.gz"
        "/srv/arr/qbittorrent/qBittorrent/BT_backup/a.torrent"
        "/srv/arr/qbittorrent/qBittorrent/qBittorrent.conf"
        "/var/lib/private/AdGuardHome/AdGuardHome.yaml"
      ];
      dropped = [
        "/srv/arr/grimmory/data/bookdrop_temp/1.jpg"
        "/srv/arr/qbittorrent/qBittorrent/GeoDB/dbip-country-lite.mmdb"
        "/srv/arr/shelfmark/users.db"
        "/var/lib/private/AdGuardHome/data/querylog.json"
        "/var/lib/suwayomi-server/.local/share/Tachidesk/database.mv.db"
      ];
    };
  };

  check =
    host:
    { kept, dropped }:
    let
      jobs = self.nixosConfigurations.${host}.config.services.restic.backups;
      # Every job has the same paths and patterns.
      job = lib.head (lib.attrValues jobs);
    in
    ''
      echo "${host}"
      root=$PWD/${host}
      for file in ${lib.escapeShellArgs (kept ++ dropped)}; do
        mkdir -p "$root$(dirname "$file")"
        echo "$file" > "$root$file"
      done

      sed "s|^/|$root/|" ${pkgs.writeText "exclude" (lib.concatLines job.exclude)} > exclude
      paths=()
      for path in ${lib.escapeShellArgs job.paths}; do
        if [ -e "$root$path" ]; then paths+=("$root$path"); fi
      done
      restic backup --quiet --exclude-file exclude "''${paths[@]}"

      restic ls latest | sed "s|^$root||" > saved
      for file in ${lib.escapeShellArgs kept}; do
        grep -qxF "$file" saved || fail "${host}: $file is not backed up"
      done
      for file in ${lib.escapeShellArgs dropped}; do
        if grep -qxF "$file" saved; then fail "${host}: $file is backed up"; fi
      done
    '';
in
pkgs.runCommand "check-backup-excludes" { nativeBuildInputs = [ pkgs.restic ]; } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export HOME=$PWD RESTIC_REPOSITORY=$PWD/repo RESTIC_PASSWORD=x
  restic init --quiet
  ${lib.concatStrings (lib.mapAttrsToList check cases)}
  touch "$out"
''
