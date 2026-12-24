# modules/services/monitoring/push-canary.nix
#
# Proves, every five minutes, that a push can reach a phone away from home:
# publishes to ntfy through its public hostname, reads the message back, and
# only then pings an outside heartbeat service. When ntfy, the tunnel, the
# token or this host fails, the pings stop and that service sends the page, on
# a channel this fleet has no part in.
#
# - Hostnames are resolved over DoH. The fleet's resolver answers with Caddy's
#   LAN address (adguard-home.nix), so an ordinary lookup would skip the tunnel
#   and stay green through the outage this is here to notice.
# - Run it on the host that runs ntfy. Anywhere else, that machine going down
#   would report a push outage that is not happening.
# - A failed round trip is logged and exits 0. A failed unit would be counted
#   by upgrade-verify against a deploy that is fine, whenever the peer or the
#   tunnel happens to be restarting.
# - It has its own topic, which no phone subscribes to.
#
# SETUP (one-time):
#  1. On healthchecks.io add a check named `push-canary`: cron schedule
#     `*/5 0-3,5-23 * * *`, time zone Australia/Perth, grace 15 minutes. The
#     gap is the 04:00-05:00 reboot window. Notify through Pushover, never
#     through this fleet's ntfy.
#  2. Put its ping URL in secrets/homelab01.yaml as
#     `monitoring/heartbeat/push-canary-url`. The URL is a credential: anyone
#     holding it can keep the check green.
#  3. Set `cg.service.monitoring.pushCanary.enable = true` on homelab01.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.monitoring.pushCanary;
  inherit (config.cg.service.monitoring.alertmanager) ntfy;

  canary = pkgs.writeShellApplication {
    name = "push-canary";
    runtimeInputs = [
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      token="$(<"$CREDENTIALS_DIRECTORY/token")"
      ping_url="$(<"$CREDENTIALS_DIRECTORY/ping-url")"
      topic=${lib.escapeShellArg "${ntfy.baseUrl}/${cfg.topic}"}

      fetch() {
        curl --silent --show-error --fail --max-time 20 \
          --doh-url ${lib.escapeShellArg cfg.dohUrl} "$@"
      }

      # Secrets go through file descriptors, which `ps` does not show.
      ntfy() {
        fetch --header @<(printf 'Authorization: Bearer %s\n' "$token") "$@"
      }

      round_trip() {
        local id
        id="$(ntfy --header "Priority: min" --data "push canary" "$topic" | jq -er .id)" || return 1
        ntfy "$topic/json?poll=1&since=10m" | jq -es --arg id "$id" 'any(.id == $id)' > /dev/null
      }

      if ! round_trip; then
        echo "push round trip through $topic failed; not pinging" >&2
        exit 0
      fi

      fetch --output /dev/null --config <(printf 'url = "%s"\n' "$ping_url") \
        || echo "push works, but the heartbeat ping failed" >&2
    '';
  };
in
{
  options.cg.service.monitoring.pushCanary = {
    enable = lib.mkEnableOption "the end-to-end push canary";

    topic = lib.mkOption {
      type = lib.types.str;
      default = "push-canary";
      description = "ntfy topic the canary publishes to; not one to subscribe to";
    };

    dohUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://1.1.1.1/dns-query";
      description = "DNS-over-HTTPS resolver, by address so that finding it needs no DNS";
    };

    pingUrlSecret = lib.mkOption {
      type = lib.types.str;
      default = "monitoring/heartbeat/push-canary-url";
      description = "Sops secret holding the heartbeat check's ping URL";
    };
  };

  config = lib.mkIf cfg.enable {
    # Root-only; only PID 1 reads them, for LoadCredential. The token is the
    # bridge's own, so a token that stops working for alerts fails here too.
    sops.secrets.${ntfy.tokenSecret} = { };
    sops.secrets.${cfg.pingUrlSecret} = { };

    systemd.services.push-canary = {
      description = "Push notification round trip";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];

      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe canary;
        TimeoutStartSec = "2min";

        LoadCredential = [
          "token:${config.sops.secrets.${ntfy.tokenSecret}.path}"
          "ping-url:${config.sops.secrets.${cfg.pingUrlSecret}.path}"
        ];
        DynamicUser = true;
        CapabilityBoundingSet = "";
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        PrivateDevices = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        RestrictAddressFamilies = [
          "AF_INET"
          "AF_INET6"
          "AF_UNIX"
        ];
        RestrictNamespaces = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" ];
      };
    };

    # On the clock rather than an interval, so pings line up with the check's
    # cron schedule.
    systemd.timers.push-canary = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*:0/5";
        AccuracySec = "1s";
      };
    };
  };
}
