# Reverse Proxy - Caddy with Automatic TLS via DNS Challenge
#
# Provides:
# - Reverse proxy for all homelab services
# - Automatic TLS certificates from Let's Encrypt
# - DNS-01 challenge via Cloudflare (works for internal-only services)
# - Individual certificates per service (as requested for learning)
#
# WHAT IT PROXIES:
# One vhost per entry in `cg.publish`, which the modules that run the services
# contribute to themselves - this module keeps no list of its own. See
# modules/nixos/publish.nix.
#
# WHO REACHES IT:
# Everyone. LAN clients connect directly; the internet arrives through
# cloudflared, which dials this proxy over loopback (ADR 0016). Access rules,
# rate limits and the address services see all use `client_ip`, which is the
# visitor on either path.
#
# Prerequisites:
# - Domain DNS managed by Cloudflare
# - Cloudflare API token with Zone:DNS:Edit permissions
# - Token stored in sops as "cloudflare/api-token"
#
# Certificate Strategy:
# - Each service gets its own certificate via DNS-01 challenge
# - No need for port 80/443 to be publicly accessible
# - Certs auto-renew before expiry
#
# To switch to wildcard later, change the virtualHosts to use:
#   "*.${domain}" = { ... }
# and add a single tls block with the dns challenge
#
# ════════════════════════════════════════════════════════════════════════════
# Caddy build: packages/caddy-with-plugins
# ════════════════════════════════════════════════════════════════════════════
# Caddy ships with the Cloudflare DNS and rate-limit plugins, built in
# packages/caddy-with-plugins. The plugin pins and the vendor `hash` live
# there - not here - and are refreshed by that package's own updateScript
# (weekly PR via .github/workflows/package-update.yml). The hash covers the
# vendored Go modules and drifts even under a pinned nixpkgs (transitive deps
# resolve at build time), which used to red CI until someone hand-updated it -
# see https://github.com/nixos/nixpkgs/issues/450289.
# ════════════════════════════════════════════════════════════════════════════
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.reverse-proxy;
  fleet = config.cg.fleet;
  inherit (fleet) domain;

  # Caddy with the Cloudflare DNS and rate-limit plugins, built and refreshed
  # in packages/caddy-with-plugins (see the header comment above).
  caddyWithPlugins = pkgs.caddy-with-plugins;

  # Who counts as local: the LAN, this host by its LAN address, and containers
  # on arr-network. Tested with `client_ip`, never `remote_ip`: the tunnel
  # dials Caddy from loopback, so by `remote_ip` every visitor from the
  # internet is 127.0.0.1.
  #
  # Loopback is left out on purpose. A request whose `client_ip` is loopback
  # came through the tunnel without naming its visitor, so it is refused or
  # limited like any stranger's.
  localRanges = "${fleet.lan.cidr} 10.89.0.0/24 192.168.0.0/16";

  # Requests one client may make to one service per minute, by profile. A
  # ceiling on floods and scans rather than a shaper: a page of posters or one
  # load of Home Assistant's frontend is hundreds of requests at once. The
  # window is short so that a client that trips it is let back in quickly.
  volumeLimits = {
    media = 1200;
    admin = 300;
    none = null;
  };

  # Zones are named after the service because the plugin keeps one set of
  # counters per zone name across the whole server: a name shared by two
  # vhosts is one budget shared by both.
  #
  # An IPv6 visitor is counted by its /56. Anyone can get a /48, which holds
  # 65,536 networks of /64: counted by those, one visitor has that many budgets
  # and can fill Caddy's memory with their buffers. It holds only 256 of /56.
  # Where a provider gives homes a /64 each, neighbours share a budget.
  #
  # Local clients are exempt. Services call each other through this proxy, so
  # Seerr signing its users in to Jellyfin would spend one client's logins.
  mkRateLimit =
    {
      subdomain,
      rateLimitProfile,
      loginPaths,
      ...
    }:
    let
      events = volumeLimits.${rateLimitProfile};
      # Most of these services also answer with a trailing slash, which Caddy
      # treats as a different path.
      paths = lib.concatMap (
        path: [ path ] ++ lib.optional (!lib.hasSuffix "*" path) "${path}/"
      ) loginPaths;
      volumeZone = lib.optionalString (events != null) ''
        zone ${subdomain}_volume {
          match {
            not client_ip ${localRanges}
          }
          key {client_ip}
          ipv6_prefix 56
          events ${toString events}
          window 1m
        }
      '';
      loginZone = lib.optionalString (loginPaths != [ ]) ''
        zone ${subdomain}_login {
          match {
            method POST
            path ${lib.concatStringsSep " " paths}
            not client_ip ${localRanges}
          }
          key {client_ip}
          ipv6_prefix 56
          events 20
          window 5m
        }
      '';
    in
    lib.optionalString (volumeZone + loginZone != "") ''
      rate_limit {
        ${volumeZone}
        ${loginZone}
        log_key
      }
    '';

  # Helper to create a reverse proxy virtual host with TLS
  # Each service gets its own cert via DNS-01 challenge
  #
  # Takes a `cg.publish` entry whole, so every field it reads has already been
  # given a type and a default by modules/nixos/publish.nix rather than here.
  mkProxyHost =
    {
      subdomain,
      port,
      upstream,
      localOnly,
      refuseFromInternet,
      extraConfig,
      proxyExtraConfig,
      # `probe` and `probePath` are the monitoring consumer's business.
      ...
    }@svc:
    {
      "${subdomain}.${domain}" = {
        extraConfig = ''
          ${lib.optionalString (!localOnly) ''
            # `?` fills in what the service left unset: several send stricter
            # values of their own, and a second copy of a header is a conflict.
            header {
              ?X-Frame-Options "SAMEORIGIN"
              ?X-Content-Type-Options "nosniff"
              ?Referrer-Policy "strict-origin-when-cross-origin"
              >Strict-Transport-Security "max-age=31536000; includeSubDomains; preload"
            }

            ${mkRateLimit svc}

            ${lib.optionalString (refuseFromInternet != "") ''
              @refused {
                not client_ip ${localRanges}
                ${refuseFromInternet}
              }
              respond @refused "Access denied" 403
            ''}
          ''}

          ${lib.optionalString localOnly ''
            # Restrict to local network only
            @denied not client_ip ${localRanges}
            respond @denied "Access denied" 403
          ''}

          # Several services send their scripts uncompressed, and away from
          # home those cross the house's upload link. Responses that are
          # already encoded pass through untouched.
          encode zstd gzip

          reverse_proxy ${upstream}:${toString port} {
            header_up Host {host}
            header_up X-Real-IP {client_ip}
            header_up X-Forwarded-For {client_ip}
            header_up X-Forwarded-Proto {scheme}
            ${proxyExtraConfig}
          }

          ${extraConfig}
        '';
      };
    };
in
{
  # Reads config.cg.fleet and config.cg.publish, so it declares both - see
  # modules/nixos/fleet.nix and modules/nixos/publish.nix.
  imports = [
    ../nixos/fleet.nix
    ../nixos/publish.nix
  ];

  options.cg.service.reverse-proxy = {
    enable = lib.mkEnableOption "Caddy reverse proxy with automatic TLS";

    email = lib.mkOption {
      type = lib.types.str;
      description = "Email for Let's Encrypt account notifications";
      example = "admin@example.com";
    };

    cloudflareTokenFile = lib.mkOption {
      type = lib.types.path;
      description = "Path to file containing Cloudflare API token";
      example = "/run/secrets/cloudflare-api-token";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Open firewall for HTTP (80) and HTTPS (443)";
    };
  };

  config = lib.mkIf cfg.enable {
    # Cloudflare API token for Caddy DNS challenge
    # sops-nix creates this as an environment file that Caddy can read
    sops.secrets."cloudflare/api-token" = {
      # IMPORTANT: The secret value should be JUST the token, not "CF_API_TOKEN=..."
      # sops-nix will create the file, and we use a template to make it an env file
      owner = "caddy";
      group = "caddy";
      mode = "0400";
      restartUnits = [ "caddy.service" ];
    };

    # Create an environment file from the secret
    # This converts the raw token into CF_API_TOKEN=<token> format
    sops.templates."caddy-cloudflare-env" = {
      content = ''
        CF_API_TOKEN=${config.sops.placeholder."cloudflare/api-token"}
      '';
      owner = "caddy";
      group = "caddy";
      mode = "0400";
    };

    # Use Caddy with Cloudflare DNS plugin
    services.caddy = {
      enable = true;
      package = caddyWithPlugins;

      # Global Caddy configuration
      globalConfig = ''
        # Email for Let's Encrypt
        email ${cfg.email}

        # Use Let's Encrypt production (comment out for testing)
        acme_ca https://acme-v02.api.letsencrypt.org/directory

        # Global DNS challenge config using environment variable
        # The token is loaded via systemd EnvironmentFile
        # Sets resolvers to cloudflare dns to avoid split-horizon dns issues
        cert_issuer acme {
          dns cloudflare {env.CF_API_TOKEN}
          resolvers 1.1.1.1
        }

        # cloudflared connects from loopback and names the visitor in
        # Cf-Connecting-Ip, which Cloudflare's edge overwrites, so a visitor
        # cannot choose it. From any other address the header is ignored.
        servers {
          trusted_proxies static 127.0.0.1/32 ::1/128
          client_ip_headers Cf-Connecting-Ip
        }

        # The default log only carries errors, and a refused request is logged
        # as information. The `key` field is the client's address.
        log rate_limit {
          include http.handlers.rate_limit
        }
      '';

      # One vhost per published service. The registry is contributed to by
      # the modules that run the services (see modules/nixos/publish.nix), so
      # a port change in one of them moves the proxy with it instead of
      # leaving it pointed at nothing.
      virtualHosts = lib.foldl' (acc: svc: acc // (mkProxyHost svc)) { } (
        lib.attrValues config.cg.publish
      );
    };

    # Firewall
    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [
        80 # HTTP (redirects to HTTPS)
        443 # HTTPS
      ];
    };

    # Caddy systemd service configuration
    systemd.services.caddy = {
      # nixpkgs stops restarting Caddy after 10 starts in 4 hours. A flood that
      # keeps reaching MemoryMax would then take every service down until
      # someone started it by hand.
      startLimitIntervalSec = lib.mkForce 0;

      serviceConfig = {
        # Load Cloudflare token as environment variable
        # The file should contain: CF_API_TOKEN=your-token-here
        EnvironmentFile = cfg.cloudflareTokenFile;

        # The rate limiter keeps a buffer for every visitor it has seen in the
        # last minutes, so a flood from many addresses grows without bound.
        # Ordinary use is well under 100 MB; past this, Caddy restarts rather
        # than taking the host's memory.
        MemoryMax = "1G";

        # Caddy needs to read the token file
        SupplementaryGroups = [ config.users.groups.keys.name or "keys" ];
      };
    };
  };
}
