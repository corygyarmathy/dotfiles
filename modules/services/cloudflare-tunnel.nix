# Cloudflare Tunnel - Zero Trust network access
#
# Provides:
# - Secure tunnel to Cloudflare edge without opening firewall ports
# - A public DNS record for each hostname. Records are added, never removed: see
#   "Turning off a public app" in docs/runbooks/tunnel-and-probes.md
# - Protection against DDoS and direct IP exposure
#
# WHAT IT EXPOSES:
# Every entry in `cg.publish` with `localOnly = false` - the same registry the
# reverse proxy reads, so the two cannot disagree about a port or a hostname.
# See modules/nixos/publish.nix.
#
# Architecture:
# - cloudflared daemon runs on the fleet's gateway host
# - Registers DNS routes in Cloudflare
# - Creates outbound tunnel to Cloudflare
# - Every hostname is handed to this host's Caddy, which applies the same
#   headers, rate limits and routing as it does for the LAN (ADR 0016)
# - Works through CGNAT and dynamic IPs
#
# Prerequisites:
# - Cloudflare account with domain
# - Credentials stored in sops
#
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.cloudflare-tunnel;

  # Everything this host publishes that is not LAN-only. `cg.publish` is the
  # same registry the reverse proxy builds its vhosts from (see
  # modules/nixos/publish.nix), so the tunnel and Caddy cannot disagree about
  # a port; the filter is the whole of what makes a service public.
  publicServices = lib.filterAttrs (_: svc: !svc.localOnly) config.cg.publish;

  # Build the list of public hostnames at eval time
  publicHostnames = map (svc: "${svc.subdomain}.${cfg.domain}") (lib.attrValues publicServices);

  # One hostname failing must not stop the others, but it must fail the unit:
  # the fleet resolves these names to the LAN, so no probe notices one missing
  # from public DNS. Retried for two minutes first, because this runs at every
  # boot and Cloudflare being briefly out of reach is not a broken generation.
  routeScript = pkgs.writeShellScript "cloudflared-route-dns" ''
    TUNNEL_ID=$(cat ${config.sops.secrets."cloudflare/tunnel-id".path})
    pending=(${lib.escapeShellArgs publicHostnames})
    for attempt in 1 2 3 4 5; do
      [ "$attempt" = 1 ] || sleep "''${ROUTE_RETRY_DELAY:-30}"
      failed=()
      for hostname in "''${pending[@]}"; do
        echo "Registering DNS route for $hostname..."
        ${pkgs.cloudflared}/bin/cloudflared tunnel \
          --origincert ${config.sops.secrets."cloudflare/origin-cert".path} \
          route dns "$TUNNEL_ID" "$hostname" || failed+=("$hostname")
      done
      [ "''${#failed[@]}" -gt 0 ] || exit 0
      pending=("''${failed[@]}")
    done
    echo "Not registered in public DNS: ''${pending[*]}" >&2
    exit 1
  '';
in
{
  # Reads config.cg.fleet and config.cg.publish, so it declares both - see
  # modules/nixos/fleet.nix and modules/nixos/publish.nix.
  imports = [
    ../nixos/fleet.nix
    ../nixos/publish.nix
  ];

  options.cg.service.cloudflare-tunnel = {
    enable = lib.mkEnableOption "Cloudflare Tunnel for zero-trust access";

    domain = lib.mkOption {
      type = lib.types.str;
      default = config.cg.fleet.domain;
      defaultText = lib.literalExpression "config.cg.fleet.domain";
      description = "Domain name for services";
    };

  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.cg.service.reverse-proxy.enable or false;
        message = "cloudflare-tunnel hands every request to this host's Caddy, so it requires cg.service.reverse-proxy.enable = true";
      }
    ];

    # Cloudflare tunnel credentials and ID
    sops = {
      secrets = {
        "cloudflare/tunnel-credentials" = {
          owner = "cloudflared";
          group = "cloudflared";
          mode = "0400";
          restartUnits = [ "cloudflared-tunnel.service" ];
        };

        "cloudflare/tunnel-id" = {
          owner = "cloudflared";
          group = "cloudflared";
          mode = "0400";
          restartUnits = [ "cloudflared-tunnel.service" ];
        };
        "cloudflare/origin-cert" = {
          owner = "cloudflared";
          group = "cloudflared";
          mode = "0400";
        };
      };

      # Generate cloudflared config using sops template
      # This allows us to inject the tunnel ID from secrets
      templates."cloudflared-config.yml" = {
        content = builtins.toJSON {
          tunnel = config.sops.placeholder."cloudflare/tunnel-id";
          credentials-file = config.sops.secrets."cloudflare/tunnel-credentials".path;

          # Ingress rules - routes traffic based on hostname
          ingress =
            # Public services only (where localOnly = false), all of them to
            # Caddy. Where the service itself runs is Caddy's `upstream`.
            (map (hostname: {
              inherit hostname;
              service = "https://127.0.0.1:443";
              originRequest = {
                httpHostHeader = hostname;
                # Caddy picks the vhost and its certificate by SNI.
                originServerName = hostname;
                # The connection never leaves loopback, so verifying proves
                # nothing, and a late renewal would take the service offline.
                noTLSVerify = true;
              };
            }) publicHostnames)

            # Required catch-all rule
            ++ [
              {
                service = "http_status:404";
              }
            ];
        };
        restartUnits = [ "cloudflared-tunnel.service" ];
        owner = "cloudflared";
        group = "cloudflared";
        mode = "0400";
      };
    };

    # Create cloudflared user
    users.users.cloudflared = {
      isSystemUser = true;
      group = "cloudflared";
      description = "Cloudflare Tunnel daemon user";
    };

    users.groups.cloudflared = { };

    # Register cloudflare DNS routes
    systemd.services.cloudflared-route-dns = {
      description = "Register Cloudflare Tunnel DNS routes";
      after = [
        "network-online.target"
        "cloudflared-tunnel.service"
      ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "cloudflared";
        Group = "cloudflared";
        ExecStart = routeScript;
      };
    };

    # Cloudflared tunnel service
    systemd.services.cloudflared-tunnel = {
      description = "Cloudflare Tunnel";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];

      serviceConfig = {
        Type = "simple";
        User = "cloudflared";
        Group = "cloudflared";
        ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --metrics 0.0.0.0:20241 --config ${
          config.sops.templates."cloudflared-config.yml".path
        } run";
        Restart = "on-failure";
        RestartSec = "5s";

        # Security hardening
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };
    # Expose metrics for monitoring
    networking.firewall.allowedTCPPorts = [ 20241 ];
  };
}
