# Everything Presence Zone Configurator
#
# Provides:
# - The room and zone editor for Everything Presence mmWave sensors, which
#   Home Assistant has adopted through ESPHome
# - Firmware updates for those sensors, served to them over the LAN
#
# Architecture:
# - Upstream's standalone build (packages/everything-presence-zone-configurator)
#   rather than its Home Assistant add-on: add-ons need the Supervisor, which
#   services.home-assistant does not have.
# - Talks to Home Assistant's API over loopback with a long-lived access
#   token, so it runs on the same host. It never talks to the sensors itself;
#   they fetch firmware from it.
# - Zones live on the sensor. The room layouts and the device mappings live in
#   /var/lib/private/everything-presence-zone-configurator, which the host
#   backs up.
#
# Non-obvious implementation notes:
# - The UI has no login, and whoever reaches it acts with the token. It binds
#   loopback only and is reached through Caddy; never set
#   `cg.publish.everything-presence-zone-configurator.localOnly = false`.
# - The firmware server is the exception: sensors download from it over plain
#   HTTP, so its port is open. It serves only cached firmware.
# - The address it gives sensors is set, not detected: detection takes the
#   first non-loopback interface, and here that could be podman's bridge.
# - It exits when Home Assistant is not answering, and Home Assistant takes a
#   while to. A failed first start during a switch fails the whole nightly
#   upgrade, hence the wait. Once running it reconnects by itself.
#
# Secrets required (which file they live in is decided by cg.sops-nix; see
# secrets/README.md):
#   home-assistant/zone-configurator-token: <long-lived access token, from
#     Home Assistant: user profile → Security → Long-lived access tokens>
#
# Post-deploy setup:
#   1. Adopt the sensor in Home Assistant through ESPHome.
#   2. Open https://presence.<domain> and follow the wizard.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.everything-presence-zone-configurator;
  homeAssistant = config.cg.service.home-assistant;
  homeAssistantUrl = "http://127.0.0.1:${toString homeAssistant.port}";

  name = "everything-presence-zone-configurator";
  tokenSecret = "home-assistant/zone-configurator-token";
in
{
  imports = [
    ../nixos/fleet.nix
    ../nixos/publish.nix
    ./home-assistant.nix
  ];

  options.cg.service.everything-presence-zone-configurator = {
    enable = lib.mkEnableOption "the Everything Presence Zone Configurator";

    port = lib.mkOption {
      type = lib.types.port;
      default = 42069;
      description = "Port the UI listens on (loopback only).";
    };

    firmwarePort = lib.mkOption {
      type = lib.types.port;
      default = 38080;
      description = "Port sensors download firmware from, over the LAN.";
    };

    firmwareAddress = lib.mkOption {
      type = lib.types.str;
      default = config.cg.fleet.hosts.${config.networking.hostName}.address;
      defaultText = lib.literalExpression "this host's address in the fleet";
      description = "Address sensors download firmware from.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = homeAssistant.enable;
        message = "${name} reaches Home Assistant over loopback, so it requires cg.service.home-assistant.enable = true";
      }
    ];

    cg.publish.${name} = {
      subdomain = "presence";
      port = cfg.port;
      probePath = "/api/health";
    };

    # Root-only; only PID 1 reads it, for LoadCredential.
    sops.secrets.${tokenSecret}.restartUnits = [ "${name}.service" ];

    networking.firewall.allowedTCPPorts = [ cfg.firmwarePort ];

    systemd.services.${name} = {
      description = "Everything Presence Zone Configurator";
      wantedBy = [ "multi-user.target" ];
      wants = [ "home-assistant.service" ];
      after = [
        "network.target"
        "home-assistant.service"
      ];

      environment = {
        PORT = toString cfg.port;
        HA_BASE_URL = homeAssistantUrl;
        HA_LONG_LIVED_TOKEN_FILE = "%d/token";
        DATA_DIR = "%S/${name}";
        FIRMWARE_CACHE_DIR = "%C/${name}";
        FIRMWARE_LAN_PORT = toString cfg.firmwarePort;
        FIRMWARE_LAN_IP = cfg.firmwareAddress;
      };

      serviceConfig = {
        # See the header.
        ExecStartPre = "${lib.getExe pkgs.curl} --silent --fail --output /dev/null --retry 120 --retry-delay 2 --retry-max-time 240 --retry-all-errors ${homeAssistantUrl}/manifest.json";
        ExecStart = lib.getExe pkgs.${name};
        TimeoutStartSec = "5min";
        Restart = "on-failure";
        RestartSec = "30s";

        LoadCredential = [ "token:${config.sops.secrets.${tokenSecret}.path}" ];
        DynamicUser = true;
        StateDirectory = name;
        CacheDirectory = name;
        UMask = "0077";

        CapabilityBoundingSet = "";
        DevicePolicy = "closed";
        LockPersonality = true;
        # No MemoryDenyWriteExecute: V8 compiles at runtime.
        PrivateDevices = true;
        PrivateUsers = true;
        ProcSubset = "pid";
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK" # os.networkInterfaces()
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [
          "@system-service"
          "~@privileged"
        ];
      };
    };
  };
}
