# qBittorrent - Torrent Download Client
# Handles torrent downloads for Sonarr and Radarr
# Optionally routes through Gluetun VPN for privacy
#
# SETUP AFTER DEPLOYMENT:
# 1. Access web UI at https://downloads.<domain>
# 2. Default credentials are in the container logs (first run)
# 3. Configure download paths:
#    - Default Save Path: /data/downloads/complete
#    - Keep incomplete torrents in: /data/downloads/incomplete
# 4. Enable "Create subfolder for multi-file torrents" for organization
#
# VPN MODE (vpn.enable = true):
# - All traffic routes through Gluetun (ProtonVPN WireGuard)
# - Port forwarding is automatically synced to qBittorrent
# - Web UI is exposed via Gluetun container
#
# SOPS SECRETS REQUIRED:
# - media-stack/qbittorrent/username
# - media-stack/qbittorrent/password
# - media-stack/vpn/wireguard-private-key (if VPN enabled)
#
# MIGRATION NOTES (homelab02 NAS):
# qBittorrent will MOVE to homelab02 (storage server).
# - Downloads happen directly on the NAS drives
# - Sonarr/Radarr on homelab01 will connect via network
# - Update download client URLs in Sonarr/Radarr to homelab02
{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.cg.service.qbittorrent;
  stack = config.cg.service.media-stack;
in
{
  # Reads config.cg.fleet, so it declares it - see modules/nixos/fleet.nix.
  imports = [
    ../../nixos/fleet.nix
    ../../nixos/publish.nix
  ];

  options.cg.service.qbittorrent = {
    enable = lib.mkEnableOption "qBittorrent torrent client";

    port = lib.mkOption {
      type = lib.types.port;
      default = 8080;
      description = "Port for qBittorrent web UI";
    };

    vpn = {
      enable = lib.mkEnableOption "VPN for torrent traffic via Gluetun";

      serverCountry = lib.mkOption {
        type = lib.types.str;
        default = "Australia";
        description = "ProtonVPN server country";
      };

      provider = lib.mkOption {
        type = lib.types.str;
        default = "protonvpn";
        description = "VPN service provider for Gluetun";
      };

      syncReadyTimeoutSeconds = lib.mkOption {
        type = lib.types.ints.positive;
        default = 90;
        description = ''
          How long `vpn-port-sync` waits for gluetun to report an active VPN
          connection before skipping the run (polling every 5 seconds). A
          skipped run retries on the next timer fire; a gluetun that never
          connects is alerted separately by `GluetunVpnDisconnected`.
        '';
      };

      qbtReadyTimeoutSeconds = lib.mkOption {
        type = lib.types.ints.positive;
        default = 120;
        description = ''
          How long `vpn-port-sync` waits for qBittorrent's WebUI to accept
          connections before skipping the run (polling every 5 seconds).
          Covers a cold boot where the container unit reports "started"
          before the app inside has bound its port, including however long
          `--pull=newer` takes to fetch a fresh image. A skipped run retries
          on the next timer fire.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # The WebUI's CSRF protection rejects a proxied request that still
    # carries Origin or Referer, so the proxy config travels with the
    # module rather than being remembered by whichever host runs it.
    cg.publish.qbittorrent = {
      subdomain = "downloads";
      port = cfg.port;
      proxyExtraConfig = ''
        # qBittorrent auth fix - strip headers that trigger CSRF protection
        header_up -Origin
        header_up -Referer
        # Increase timeouts for large torrent lists
        transport http {
          response_header_timeout 30s
        }
      '';
    };

    # Require media-stack infrastructure
    assertions = [
      {
        assertion = stack.enable;
        message = "qbittorrent requires media-stack to be enabled (cg.service.media-stack.enable = true)";
      }
    ];

    # Sops secrets
    sops.secrets = {
      "media-stack/qbittorrent/username" = { };
      "media-stack/qbittorrent/password" = { };
      "media-stack/vpn/http-api-key" = { };
    }
    // lib.optionalAttrs cfg.vpn.enable {
      "media-stack/vpn/wireguard-private-key" = { };
    };

    # Create config directories
    systemd.tmpfiles.rules = [
      "d ${stack.configPath}/qbittorrent 0775 ${stack.user} ${stack.group} -"
    ]
    ++ lib.optionals cfg.vpn.enable [
      "d ${stack.configPath}/gluetun 0775 ${stack.user} ${stack.group} -"
    ];

    # Container definitions
    virtualisation.oci-containers.containers = {
      # Gluetun VPN container (when VPN enabled)
      gluetun = lib.mkIf cfg.vpn.enable {
        image = "qmcgaw/gluetun:latest";
        environment = {
          VPN_SERVICE_PROVIDER = cfg.vpn.provider;
          VPN_TYPE = "wireguard";
          SERVER_COUNTRIES = cfg.vpn.serverCountry;
          VPN_PORT_FORWARDING = "on";
          FIREWALL_OUTBOUND_SUBNETS = "10.89.0.0/24,${config.cg.fleet.lan.cidr}";
          TZ = config.time.timeZone;
        };
        environmentFiles = [
          config.sops.secrets."media-stack/vpn/wireguard-private-key".path
          config.sops.secrets."media-stack/vpn/http-api-key".path
        ];
        volumes = [
          "${stack.configPath}/gluetun:/gluetun"
        ];
        ports = [
          "127.0.0.1:${toString cfg.port}:8080"
          "127.0.0.1:8000:8000"
        ]
        ++ lib.optionals config.cg.service.cross-seed.enable [
          "127.0.0.1:${toString config.cg.service.cross-seed.port}:2468"
        ]
        # Shelfmark shares this namespace too, so its UI is published here for
        # the same reason cross-seed's is.
        ++ lib.optionals config.cg.service.shelfmark.enable [
          "127.0.0.1:${toString config.cg.service.shelfmark.port}:${toString config.cg.service.shelfmark.port}"
        ];
        extraOptions = [
          "--pull=newer"
          "--network=arr-network"
          "--cap-add=NET_ADMIN"
          "--device=/dev/net/tun:/dev/net/tun"
        ];
      };

      # qBittorrent (VPN mode - routes through Gluetun)
      qbittorrent = lib.mkIf cfg.vpn.enable {
        image = "lscr.io/linuxserver/qbittorrent:latest";
        environment = {
          PUID = toString config.users.users.${stack.user}.uid;
          PGID = toString config.users.groups.${stack.group}.gid;
          TZ = config.time.timeZone;
          WEBUI_PORT = "8080";
        };
        volumes = [
          "${stack.configPath}/qbittorrent:/config"
          "${stack.dataPath}/downloads:/data/downloads"
        ];
        dependsOn = [ "gluetun" ];
        extraOptions = [
          "--pull=newer"
          "--network=container:gluetun"
        ];
      };

      # qBittorrent (direct mode - no VPN)
      qbittorrent-direct = lib.mkIf (!cfg.vpn.enable) {
        image = "lscr.io/linuxserver/qbittorrent:latest";
        environment = {
          PUID = toString config.users.users.${stack.user}.uid;
          PGID = toString config.users.groups.${stack.group}.gid;
          TZ = config.time.timeZone;
          WEBUI_PORT = "8080";
        };
        volumes = [
          "${stack.configPath}/qbittorrent:/config"
          "${stack.dataPath}/downloads:/data/downloads"
        ];
        ports = [
          "127.0.0.1:${toString cfg.port}:8080"
          "6881:6881"
          "6881:6881/udp"
        ];
        extraOptions = [
          "--pull=newer"
          "--network=arr-network"
        ];
      };
    };

    # Service dependencies
    systemd.services = {
      podman-gluetun = lib.mkIf cfg.vpn.enable {
        after = [ "podman-network-arr.service" ];
        requires = [ "podman-network-arr.service" ];
        serviceConfig = {
          LoadCredential = [
            "gluetun-api-key:${config.sops.secrets."media-stack/vpn/http-api-key".path}"
          ];
        };
        preStart = ''
          mkdir -p ${stack.configPath}/gluetun/auth
          API_KEY=$(cat "$CREDENTIALS_DIRECTORY/gluetun-api-key" | sed 's/^HTTP_CONTROL_SERVER_API_KEY=//')
          printf '[[roles]]\nname = "vpn-port-sync"\nauth = "apikey"\napikey = "%s"\nroutes = ["GET /v1/portforward", "GET /v1/vpn/status"]\n' "$API_KEY" \
            > ${stack.configPath}/gluetun/auth/config.toml
          chmod 600 ${stack.configPath}/gluetun/auth/config.toml
        '';
      };

      podman-qbittorrent-direct = lib.mkIf (!cfg.vpn.enable) {
        after = [ "podman-network-arr.service" ];
        requires = [ "podman-network-arr.service" ];
      };

      podman-qbittorrent = lib.mkIf cfg.vpn.enable {
        # Clear stuck lockfile, preventing crashing loop
        preStart = ''
          rm -f ${stack.configPath}/qbittorrent/qBittorrent/lockfile
        '';
      };

      # VPN port forwarding sync service
      # NOTE: This script runs on the HOST, not inside a container.
      # It communicates with Gluetun and qBittorrent via their host-mapped ports.
      # Since Gluetun exposes both services to localhost (8000 for Gluetun API,
      # cfg.port for qBittorrent WebUI), localhost is the correct address here.
      vpn-port-sync = lib.mkIf cfg.vpn.enable {
        description = "Sync VPN forwarded port to qBittorrent";
        after = [
          "podman-gluetun.service"
          "podman-qbittorrent.service"
        ];
        requires = [ "podman-gluetun.service" ];

        path = [
          pkgs.curl
          pkgs.jq
        ];

        serviceConfig = {
          Type = "oneshot";
          LoadCredential = [
            "qbt-user:${config.sops.secrets."media-stack/qbittorrent/username".path}"
            "qbt-pass:${config.sops.secrets."media-stack/qbittorrent/password".path}"
            "gluetun-api-key:${config.sops.secrets."media-stack/vpn/http-api-key".path}"
          ];
        };

        script = ''
          QB_USER=$(cat "$CREDENTIALS_DIRECTORY/qbt-user")
          QB_PASS=$(cat "$CREDENTIALS_DIRECTORY/qbt-pass")
          API_KEY=$(cat "$CREDENTIALS_DIRECTORY/gluetun-api-key" | sed 's/^HTTP_CONTROL_SERVER_API_KEY=//')

          # Gate on gluetun actually being connected, not merely on its
          # container unit being active. podman-gluetun.service reaches
          # "active" as soon as the container has started; the WireGuard
          # handshake and the port-forward request happen after that. On a cold
          # boot this unit's OnBootSec fired inside that gap, exited 1, and sat
          # in the `failed` state long enough for upgrade verification to read
          # it as "the new generation came up broken" (2026-08-31).
          #
          # Connectivity is not this unit's to fail on: it is
          # gluetun-health-exporter's business and already alerts as
          # GluetunVpnDisconnected. So wait a bounded time, then skip the run
          # rather than fail it - the timer fires again every 5 minutes.
          STATUS=""
          attempts=$(( ${toString cfg.vpn.syncReadyTimeoutSeconds} / 5 ))
          while [ "$attempts" -gt 0 ]; do
            attempts=$(( attempts - 1 ))
            STATUS=$(curl -sf --max-time 5 -H "X-API-Key: $API_KEY" \
              "http://localhost:8000/v1/vpn/status" 2>/dev/null \
              | jq -r '.status // empty' 2>/dev/null)
            if [ "$STATUS" = "running" ]; then
              break
            fi
            sleep 5
          done

          if [ "$STATUS" != "running" ]; then
            echo "Gluetun did not connect within ${toString cfg.vpn.syncReadyTimeoutSeconds}s; skipping this run. Connectivity alerts separately as GluetunVpnDisconnected."
            exit 0
          fi

          FORWARDED_PORT=$(curl -sf -H "X-API-Key: $API_KEY" \
            "http://localhost:8000/v1/portforward" 2>/dev/null \
            | jq -r '.port // empty')

          if [ -z "$FORWARDED_PORT" ] || [ "$FORWARDED_PORT" = "0" ]; then
            echo "Could not get forwarded port from Gluetun (got: ''${FORWARDED_PORT:-empty})"
            exit 1
          fi

          # Gate on qBittorrent's WebUI actually accepting connections, not
          # merely on its container unit being active. podman-qbittorrent.service
          # reaches "active" as soon as the container process launches - the
          # app inside still needs a moment (and, on a cold boot, however long
          # `--pull=newer` takes) to bind its WebUI port. On 2026-09-14 this
          # unit's OnBootSec fired inside that gap: curl connection-refused on
          # the login request killed the whole script (the generated unit
          # script runs under `set -e`) before it printed anything, and it sat
          # `failed` long enough for upgrade verification to read it as "the
          # new generation came up broken" - the same class of race as the
          # gluetun wait above, just against a different dependency.
          #
          # So wait a bounded time, then skip the run rather than fail it -
          # the timer fires again every 5 minutes.
          QBT_UP=0
          attempts=$(( ${toString cfg.vpn.qbtReadyTimeoutSeconds} / 5 ))
          while [ "$attempts" -gt 0 ]; do
            attempts=$(( attempts - 1 ))
            if curl -s -o /dev/null --max-time 5 "http://localhost:${toString cfg.port}/api/v2/app/webapiVersion"; then
              QBT_UP=1
              break
            fi
            sleep 5
          done

          if [ "$QBT_UP" -ne 1 ]; then
            echo "qBittorrent WebUI did not come up within ${toString cfg.vpn.qbtReadyTimeoutSeconds}s; skipping this run."
            exit 0
          fi

          # qBittorrent >=5.2.0 returns 204 on login (not 200) and renamed
          # the session cookie from SID to QBT_SID_<port>. Using a cookie jar
          # file handles both the old and new cookie names transparently.
          COOKIE_JAR=$(mktemp)
          trap 'rm -f "$COOKIE_JAR"' EXIT

          HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' \
            -c "$COOKIE_JAR" \
            "http://localhost:${toString cfg.port}/api/v2/auth/login" \
            --data-urlencode "username=$QB_USER" \
            --data-urlencode "password=$QB_PASS")

          if [ "$HTTP_CODE" != "200" ] && [ "$HTTP_CODE" != "204" ]; then
            echo "Failed to authenticate with qBittorrent (HTTP $HTTP_CODE)"
            exit 1
          fi

          CURRENT_PORT=$(curl -sf "http://localhost:${toString cfg.port}/api/v2/app/preferences" \
            -b "$COOKIE_JAR" 2>/dev/null \
            | jq -r '.listen_port // empty')

          if [ "$CURRENT_PORT" = "$FORWARDED_PORT" ]; then
            echo "Port already correct ($FORWARDED_PORT), nothing to do"
            exit 0
          fi

          echo "Updating qBittorrent listen port: $CURRENT_PORT -> $FORWARDED_PORT"
          curl -sf "http://localhost:${toString cfg.port}/api/v2/app/setPreferences" \
            -b "$COOKIE_JAR" \
            --data-urlencode "json={\"listen_port\": $FORWARDED_PORT}"

          echo "Done"
        '';
      };
    };

    # Timers for established services
    systemd.timers = {
      vpn-port-sync = lib.mkIf cfg.vpn.enable {
        description = "Timer for VPN port sync";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "1min";
          OnUnitActiveSec = "5min";
          Unit = "vpn-port-sync.service";
        };
      };
    };

    # Firewall
    networking.firewall = {
      allowedTCPPorts = lib.optionals (!cfg.vpn.enable) [ 6881 ];
      allowedUDPPorts = lib.optionals (!cfg.vpn.enable) [ 6881 ];
    };
  };
}
