# Homelab Server - Optiplex 5080
# Primary server for self-hosted services
#
# ROLE: Compute + Streaming
# - Intel Quick Sync for Jellyfin transcoding
# - Media management (Sonarr, Radarr, Prowlarr, etc.)
# - NFS client to homelab02's storage
#
# The media-stack module here runs in "client" mode - it mounts
# storage from homelab02 via NFS.
{
  inputs,
  config,
  lib,
  pkgs,
  fleet,
  ...
}:
let
  inherit (fleet) domain;

  hostName = config.networking.hostName;

  # The fleet's always-on machines: what gets scraped, peered and backed up.
  # `peer` is the other one - this fleet has exactly two, and the day it has
  # three is the day the things below that assume one peer need revisiting.
  servers = lib.attrNames (lib.filterAttrs (_: host: host.kind == "server") fleet.hosts);
  peers = lib.remove hostName servers;
  peer = lib.head peers;

  # Fleet-wide duties this host does not own. `gateway` is its own name, but
  # reading it from ./fleet rather than assuming it keeps the two in step.
  gateway = fleet.roles.gateway;
  storage = fleet.hosts.${fleet.roles.storage};
in
{
  imports = [
    # Hardware configuration (generate with nixos-generate-config)
    ./hardware.nix

    # Quirks for this exact machine, from nixos-hardware
    inputs.hardware.nixosModules.common-cpu-intel
    inputs.hardware.nixosModules.common-pc
    inputs.hardware.nixosModules.common-pc-ssd

    # What it costs to be a machine in this fleet, and to be a server in it.
    # Decisions rather than options - see profiles/common.nix.
    ../../profiles/common.nix
    ../../profiles/server.nix

    # Server-specific service modules
    ../../modules/services

    # Shared NixOS modules (reuse what makes sense)
    ../../modules/nixos
  ];

  # ============================================================================
  # Auto-Upgrade
  # ============================================================================
  # Follows `deploy`, which CI fast-forwards only after every host builds
  # (ADR 0001). Both servers follow it and take each promoted revision the same
  # night; the canary role this host used to play was retired with the staged
  # rollout (ADR 0002).
  system.autoUpgrade = {
    enable = true;
    flake = "github:corygyarmathy/dotfiles/deploy#${hostName}";
    dates = "04:00";
    allowReboot = true;
    rebootWindow = {
      lower = "04:00";
      upper = "05:00";
    };
    randomizedDelaySec = "10min";
  };

  # ============================================================================
  # Module Toggles
  # ============================================================================
  cg = {
    # Security modules
    sops-nix.enable = true;
    ssh-hardening = {
      enable = true;
      authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGN2/Vvyb3abKAxdCYt9pxGgOho5uqtNzhpXVxGVw1gq coryg@xps15" # Allow access from your XPS 15
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPWfMUll4YosHtfkgs/68GAaszVU/VM94IrQzz4xZuPN restic-backup"
      ];
    };
    # The account deploy-rs connects as when the laptop pushes a change (items 6
    # and 10 of the hardening plan). Only the laptop needs to reach it, so only
    # the laptop's dedicated deploy key is authorized - revoking deploy access
    # must not require rotating the human admin key.
    deploy-rs = {
      enable = true;
      authorizedKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEptc3aZw3UltEoKboluqNvpFsYmirJxaoZg3AM3eB6f deploy@xps15"
      ];
    };
    kernel-hardening = {
      enable = true;
      level = "desktop";
    };
    apparmor.enable = true;
    firewall = {
      enable = true;
      # Service ports are opened by individual service modules
    };
    user-security.enable = true;

    # This host reboots unattended after an upgrade, so a kernel or initrd that
    # will not come up would otherwise need someone in front of it. Enabled
    # here first, ahead of homelab02, because homelab02 holds the pool and its
    # ESP should not be the one this is proven on.
    boot-counting.enable = true;

    # Health-gate what boot counting cannot see: a generation that boots and
    # then fails to bring its services up. Reporting only for now - rollback
    # stays off until there is evidence about how often it would fire on a
    # host that is actually fine.
    upgrade-verify = {
      enable = true;
      criticalUnits = [
        "caddy.service" # everything published is behind it
        "jellyfin.service" # the reason this host exists
        # The media tree from homelab02 is an automount, so `srv-media.mount`
        # is legitimately inactive most of the time. The automount unit is the
        # one that is always meant to be up.
        "srv-media.automount"
      ];
      # homelab02 being away is not this host's new generation's fault.
      nfs = {
        inherit (config.cg.service.media-stack.storage.nfsClients) server units;
      };
    };

    # Only announced until the boot freeze in #592 is understood: a BIOS update
    # would reboot this machine unattended. Then "Sun", the night after
    # homelab02's.
    firmware-updates.installOn = null;
  };

  # ============================================================================
  # Service Toggles
  # ============================================================================
  cg.service = {
    backup = {
      enable = true;

      # This host receives its peer's cross-server backups here
      incomingPath = "/srv/backups/${peer}";

      paths = [
        # All arr service configs — backs up the whole directory so
        # new services are captured automatically
        "/srv/arr"

        # Services with state outside /srv/arr
        "/var/lib/jellyfin"
        "/var/lib/grafana"
        "/var/lib/private/AdGuardHome"
        "/var/lib/private/autobrr"
        # Kavita, which no longer runs; what it left is excluded below. Still
        # listed because changing this list strands every older snapshot (see
        # docs/runbooks/backups.md). Remove it before deleting the directory: a
        # missing path fails the backup.
        "/var/lib/kavita"
        "/var/lib/recyclarr"

        # Home Assistant: onboarding, device pairing (Hue app key, TRADFRI
        # PSK, Kasa credentials) and automations. None of it can be regenerated
        # from this repository. Its history is left out below.
        "/var/lib/hass"

        # Home Assistant's Matter fabric (matterjs-server, a DynamicUser
        # service). Without it every Matter device has to be factory-reset
        # and paired again.
        "/var/lib/private/matterjs-server"

        # Room layouts drawn in the Zone Configurator (also a DynamicUser
        # service). The sensor holds its zones, but not the room around them.
        "/var/lib/private/everything-presence-zone-configurator"

        # Digital garden publication dates. The vault, staging and built site
        # all regenerate from Obsidian Sync / the filter, but dates.json records
        # the first day each note was published and exists nowhere else. Back up
        # only this file: the deploy-key and sync state must not leave the host.
        "/var/lib/digital-garden/dates.json"
      ];

      extraExclude = [
        # Jellyfin transcodes (large, regenerable)
        "**/transcodes/**"

        # Flaresolverr has no persistent state worth backing up
        "/srv/arr/flaresolverr/**"

        # Recyclarr guide/template repo clones (~75MB), regenerated on run
        "/var/lib/recyclarr/resources/**"

        # Jellyfin - regenerable from library scan
        "/var/lib/jellyfin/metadata/**"
        "/var/lib/jellyfin/data/trickplay/**"
        "/var/lib/jellyfin/data/attachments/**"
        "/var/lib/jellyfin/data/subtitles/**"

        # Vikunja
        "/var/lib/vikunja"

        # Home Assistant's history and statistics, and nothing else: settings,
        # users and devices are files under .storage. It starts a new one when
        # this is missing.
        "/var/lib/hass/home-assistant_v2.db"
        "/var/lib/hass/home-assistant_v2.db-wal"
        "/var/lib/hass/home-assistant_v2.db-shm"

        # Fetched from grafana.com at startup. Their settings are in Grafana's
        # database. A plugin installed by hand would have to be again.
        "/var/lib/grafana/plugins/**"

        # The DNS query log, which AdGuard itself drops after a day.
        "/var/lib/private/AdGuardHome/data/querylog.json*"

        # Audio and video fingerprints, computed again when needed. The
        # segments found with them are in introskipper-v2.db.
        "/var/lib/jellyfin/data/introskipper/introskipper-cache.db*"

        # Event history and strikes. The settings are in cleanuparr.db.
        "/srv/arr/cleanuparr/events.db*"

        # Left on disk by services that no longer run here.
        "/srv/arr/huntarr/**"
        "/srv/arr/recyclarr/**" # it now runs from /var/lib/recyclarr
        "/srv/arr/wizarr/**"
        "/var/lib/kavita/**"
      ];

      repositories = {
        # Cross-server: back up to the peer's ZFS pool
        cross-server = {
          repository = "sftp:coryg@${fleet.hosts.${peer}.address}:/srv/backups/${hostName}";
          schedule = "02:30";
        };
        # Offsite: OneDrive via rclone
        onedrive = {
          repository = "rclone:onedrive:backups/homelab/${hostName}";
          schedule = "03:00";
          # After the cross-server test, not alongside it.
          restoreTestSchedule = "Sat 13:00";
        };
        # Offsite: Backblaze B2, with a key that cannot delete (ADR 0017)
        b2 = {
          repository = "s3:https://s3.us-west-004.backblazeb2.com/hl01-restic-6f7642238d/restic";
          passwordSecret = "backups/b2/password";
          # An emptied bucket must fail the job, not get a new repository.
          initialize = false;
          s3 = {
            region = "us-west-004";
            keyIdSecret = "backups/b2/key-id";
            secretKeySecret = "backups/b2/application-key";
          };
          # After the 04:00-05:00 upgrade and reboot window, so that a slow
          # upload has nothing to run into.
          schedule = "05:30";
          # After the offsite test, which may take two hours.
          restoreTestSchedule = "Sat 15:00";
        };
      };
    };

    # -------------------------------------------------------------------------
    # AFK agent (corygyarmathy/afk-agent, `afk work`)
    # -------------------------------------------------------------------------
    # Every limit it runs with is written here; the module has no defaults
    # (#281). It answers `/review` and `/revise` on a pull request, and
    # `/implement` on an issue, on dotfiles' own tracker, and takes
    # `ready-for-agent` issues with nobody asking. The kill switch is
    # `enable = false`.
    afk-agent = {
      # Off since 2026-12-24: it had not been working for some time, and should
      # not pick up work unattended until it does.
      enable = false;
      repo = "corygyarmathy/dotfiles";
      # The App's id, from its settings URL (ADR 0006). Not a secret.
      appId = "4882603";
      # docs/agents/triage-labels.md is what earns an issue this label.
      # Both `null` turns unattended intake off and leaves commands working.
      eligibilityLabel = "ready-for-agent";
      # afk-agent#119's suggested value.
      reviewQueueLimit = 3;

      workers = 2;
      poll = "1m";
      # Over an implement run - two model runs at worst, each bounded by
      # `modelTimeout` - and over the implement gate, which builds every check
      # and host. A lease that lapses mid-transition wastes the transition.
      lease = "3h";
      # A brief GitHub or provider failure retries instead of parking - a park
      # notifies, and should mean a human is needed.
      retry = "15m";
      maxAttempts = 3;
      tokenWait = "1m";
      # The gate's builds, one at a time: homelab01 has no headroom for two.
      tokens.heavy-build = 1;

      budget = {
        age = "5m";
        threshold = 90;
      };

      # Its own topic, not the alerting stack's `alerts`, so either can be
      # muted without the other. Subscribe to it in the ntfy app.
      notifyTopic = "afk-agent";
      # With `tierWait` below, about three hours of a job deferred before a
      # tier that stays exhausted is told; a bad few minutes stays quiet.
      tierNotifyAfter = 3;

      tiers = [
        {
          name = "review";
          models = [
            "opencode-go/deepseek-v4-pro"
            "opencode-go/glm-5.3"
          ];
        }
        {
          name = "implement";
          models = [
            "opencode-go/glm-5.3-flash"
            "opencode-go/deepseek-v4.1-flash"
          ];
        }
      ];
      review = {
        tier = "review";
        needs = [ "tool_call" ];
        # The reviewing-changes skill's own defaults (afk-agent#110, #120),
        # written here so the limits are read where the host is configured.
        floor = "should-fix";
        foldCut = 50;
      };
      implement = {
        tier = "implement";
        needs = [ "tool_call" ];
        branchPrefix = "afk/";
        gateAttempts = 3;
        # afk-agent's docs/agents/triage-labels.md.
        handOffLabel = "needs-review";
        # Triage keeps tickets that need these off `ready-for-agent`
        # (docs/agents/triage-labels.md). Only a path that review cannot
        # protect belongs here: a workflow runs with the repository's secrets
        # before anyone reads it (.github/workflows/README.md), and the agent
        # holds no sops key, so it can neither make nor check a change to what
        # is encrypted or to who can decrypt it. Everything
        # else, checks/ included, is left to review: weakening a test is a
        # diff like any other.
        denylist = [
          ".github/workflows/**"
          "secrets/**"
          ".sops.yaml"
        ];
        # CI takes 4-9 minutes.
        ciWait = "2m";
        ciCeiling = "1h";
        ciFixes = 2;
        # afk-agent#107's resolution.
        sizeSignal = 400;
        # Both implement models have a 1M context and no dearer long-context
        # band, so the reason to start fresh is the quality of a long session
        # and the cache reads every turn re-sends. 200k is a judgement, not a
        # measurement (#374): revisit it with the per-turn token data.
        freshSessionAt = 200000;
      };
      revise = {
        # The push made during a revision is almost always the operator's,
        # so one is replayed onto and a second, which means they are
        # working the branch, hands it back. Each replay is another gate run.
        replays = 1;
      };
      effectRounds = 3;
      handBackLabel = "needs-decision";
      # The App's bot account, so commits link to it on GitHub. The id is
      # the bot user's (`gh api 'users/corygyarmathy-afk-agent[bot]'`), not
      # the App's.
      commitIdentity = {
        name = "corygyarmathy-afk-agent[bot]";
        email = "326868600+corygyarmathy-afk-agent[bot]@users.noreply.github.com";
      };

      modelAttempts = 2;
      tierWait = "1h";
      # Reviews take 30-40 minutes. Twice this still fits inside `lease`.
      modelTimeout = "1h";
      catalogueAge = "24h";

      # The prototype's figure, now that the gate's evaluator runs in this
      # cgroup (the builds are nix-daemon's, bounded under "Nix builds"
      # below). The 2026-09-10 global OOM on
      # this host is why there is a ceiling at all.
      maxMemory = "6G";
    };

    immich.enable = false;
    home-assistant.enable = true;
    everything-presence-zone-configurator.enable = true;
    miniflux.enable = true;
    wallabag.enable = true;

    # -------------------------------------------------------------------------
    # Digital Garden (published subset of the Obsidian vault)
    # -------------------------------------------------------------------------
    # Only notes carrying `publish: true` are ever copied out of the vault;
    # see publish-filter.py in the garden repository (the `digital-garden`
    # flake input). The site's title, links and stylesheet are not set here:
    # they live in that repository's lib/site.nix, which its preview reads
    # too, and checks/digital-garden-site.nix fails if they are.
    digital-garden = {
      enable = true;
      source = "obsidian-sync";

      # The layout is one column with a masthead, and the stylesheet the
      # templates are written against is the module's default. There is no
      # theme to switch off: what used to be a dozen disabled plugins and a
      # page of CSS undoing the rest is now just the four templates the site
      # actually uses.
    };

    vikunja.enable = false; # Todo app

    # -------------------------------------------------------------------------
    # Reverse Proxy (Caddy)
    # -------------------------------------------------------------------------
    # What it serves is not written here. Each service module contributes its
    # own entry to `cg.publish` (modules/nixos/publish.nix) and Caddy is built
    # from that, so a port lives in exactly one place. The one decision left
    # to this host is which of them answer from outside the LAN, and that is
    # the `cg.publish` block further down.
    reverse-proxy = {
      enable = true;
      email = "cory@${domain}";
      cloudflareTokenFile = config.sops.templates."caddy-cloudflare-env".path;
    };

    # The peer probes this host through its own `alive` endpoint
    # (host-alive.nix), which is decoupled from any service. This host's
    # tunnel routes both its own beacon and - because this host owns the
    # tunnel - the peer's, which the `cg.publish` block below names.
    host-alive.enable = true;

    monitoring = {
      enable = true;
      prometheus.enable = true;
      alertmanager = {
        enable = true;
        clusterPeers = peers;
        ntfy.enable = true;
        email = {
          to = "cory@${domain}";
          from = "alerts@${domain}";
          authUsername = "alerts@${domain}";
          # smarthost uses the default (smtp.protonmail.ch:587)
        };
      };

      grafana.enable = true;
      zfs.enable = false;
      cloudflaredTarget = "${gateway}:20241";

      # Reachability from outside this host (item 9 of
      # docs/plans/deployment-hardening.md). This host's own probes
      # (`httpProbes` above) run locally, so a change that cuts a host off from
      # the network looks fine from the inside. These probe the peer instead,
      # at the peer's own dedicated host-alive beacon (see
      # modules/services/host-alive.nix) - a dependency-free 200-responder that
      # is never moved or disabled with a service, so "homelab02 stops
      # answering" here really means homelab02 is out of reach, not that one of
      # its apps died. If it stops answering, this host - still up - pages.
      remoteProbes = [
        {
          name = "homelab02";
          url = "https://alive-homelab02.${domain}";
        }
      ];

      # httpProbes is not set: it defaults to every service this host
      # publishes. The two hosts used to hand-maintain overlapping lists that
      # had drifted apart by six entries, with seven proxied hostnames probed
      # from nowhere.
    };

    # -------------------------------------------------------------------------
    # Push notifications (ntfy)
    # -------------------------------------------------------------------------
    # Carries the alerting stack's page channel; the Alertmanager routing and
    # bridge live in modules/services/monitoring/monitoring.nix. First-deploy
    # bootstrap steps are documented in modules/services/ntfy.nix.
    ntfy.enable = true;

    # -------------------------------------------------------------------------
    # DNS (AdGuard Home)
    # -------------------------------------------------------------------------
    adguard-home = {
      enable = true;
      role = "primary";
      bindAddresses = [
        "127.0.0.1"
        fleet.hosts.${hostName}.address
      ];
    };

    # -------------------------------------------------------------------------
    # Media Stack (NFS Client Mode)
    # -------------------------------------------------------------------------
    # On homelab01, media-stack mounts storage from homelab02 via NFS.
    # This allows Sonarr/Radarr to manage files that live on the NAS.
    media-stack = {
      enable = true;
      dataPath = "/srv/media";
      configPath = "/srv/arr";
      user = "coryg";
      group = "media";

      # Mount from the fleet's storage host
      storage = {
        type = "nfs";
        nfsServer = storage.address;
        nfsExportPath = "/srv/media";
        nfsMountOptions = [
          "nfsvers=4.2"
          "hard" # prevents silent data loss on NFS timeouts
          "intr" # allow interrupting hung NFS operations with signals
          "timeo=150"
          "retrans=3"
          # Performance tuning for media files
          "rsize=1048576"
          "wsize=1048576"
          # Caching settings
          "ac"
          "actimeo=5"
        ];
      };
    };

    # -------------------------------------------------------------------------
    # Streaming Services (Run Locally)
    # -------------------------------------------------------------------------
    # These benefit from Quick Sync or need low-latency access

    jellyfin = {
      enable = true;
    };

    # -------------------------------------------------------------------------
    # Media Management (Run Locally)
    # -------------------------------------------------------------------------
    # These are metadata-heavy and CPU-bound, not I/O-bound.
    # They access media via NFS but don't do heavy writes.

    seerr.enable = true;
    sonarr.enable = true;
    radarr.enable = true;
    prowlarr.enable = true;
    bazarr.enable = true;
    flaresolverr.enable = true;
    recyclarr.enable = true;
    huntarr.enable = false;
    cleanuparr.enable = true;
    wizarr.enable = false;
    autobrr.enable = true;
    maintainerr.enable = true;

    # -------------------------------------------------------------------------
    # Reading Stack (Ebooks, Comics, Manga)
    # -------------------------------------------------------------------------
    # Reading lives on homelab02, where the media pool is local: Grimmory serves
    # all four library types and replaced Kavita and Audiobookshelf.
    kavita.enable = false;
    audiobookshelf.enable = false;
    # LazyLibrarian and Mylar3 were removed. Their state is still on disk at
    # /srv/arr/lazylibrarian and /srv/arr/mylar3 and in the backups; nothing
    # here deletes it. Remove those directories by hand once you are sure.

    # -------------------------------------------------------------------------
    # Download Services (NOW ON HOMELAB02)
    # -------------------------------------------------------------------------
    qbittorrent = {
      enable = false; # Moved to homelab02
      vpn.enable = true;
    };

    cross-seed = {
      enable = false; # Moved to homelab02
      torznabIndexerIds = [ 8 ];
      matchMode = "partial";
      includeSingleEpisodes = true;
    };

    unpackerr.enable = false; # Moved to homelab02

    # -------------------------------------------------------------------------
    # Cloudflare Tunnel
    # -------------------------------------------------------------------------
    # Ingress is every `cg.publish` entry with `localOnly = false`, read
    # directly by the module. The hand-written mapAttrs that used to sit here
    # was module-to-module wiring in a host file: the one place least able to
    # notice when the two sides stopped agreeing.
    cloudflare-tunnel.enable = true;
  };

  # ============================================================================
  # What this host puts on the internet
  # ============================================================================
  # Everything else about a publication - its hostname, its port, its
  # rate-limit profile - comes from the module that runs the service
  # (modules/nixos/publish.nix). Reachability does not: whether strangers can
  # reach a service is a decision about this fleet, not a property of the
  # software, so it is the one field a host writes.
  #
  # `localOnly` defaults to true, so this list is the complete answer to "what
  # is exposed", and forgetting to add something here fails closed. Anything
  # named below is also in the Cloudflare tunnel's ingress, which carries the
  # traffic to this host's Caddy (ADR 0016).
  cg.publish = {
    jellyfin.localOnly = false;
    seerr.localOnly = false; # requests.
    miniflux.localOnly = false; # rss.
    wallabag.localOnly = false; # read.
    digital-garden.localOnly = false; # garden; static and public by design.
    ntfy.localOnly = false; # push to phones on mobile data is the whole point
    home-assistant.localOnly = false; # the mobile app, and presence, away from home

    # This host's own host-alive beacon (modules/services/host-alive.nix).
    # It is declared by the module with `localOnly` left to the host; it must
    # be published publicly so the peer has a hostname to probe - whether that
    # probe crosses the LAN or the tunnel depends on the resolver, not on this
    # flag - hence `false` here.
    alive.localOnly = false;

    # The peer's host-alive beacon, published from here because this host owns
    # the tunnel. Written here rather than by the module for the same reason
    # grimmory is, but the port still comes from the peer's module - through
    # this host's own `host-alive.port`, which the module pins equal across
    # both servers (checks/publish.nix) - and the address from the fleet, so
    # neither is transcribed.
    alive-homelab02 = {
      port = config.cg.service.host-alive.port;
      upstream = storage.address;
      probe = false;
      localOnly = false; # the peer's beacon is published publicly, like any tunnel-routed service
    };

    # Grimmory is the one service this host proxies without running: it lives
    # on the storage host, where the library is on local disk rather than the
    # NFS mount (see the header of modules/services/media-stack/grimmory.nix),
    # and it is published from here because this host owns the tunnel.
    #
    # So the entry is written here rather than by the module - but the port is
    # still read from the module's own option, and the address from the fleet,
    # so neither is transcribed.
    grimmory = {
      port = config.cg.service.grimmory.port;
      upstream = storage.address;
      localOnly = false; # readers need external access
      rateLimitProfile = "media";
      loginPaths = [ "/api/v1/auth/login" ];
    };
  };

  # ============================================================================
  # Hardware
  # ============================================================================
  # The NIC to arm for Wake-on-LAN. profiles/server.nix decides that this
  # machine should wake; only the machine knows what its interface is called.
  cg.wake-on-lan.interfaces = [ "eno1" ];

  # This machine's switch port can take minutes to link after boot, longer
  # than NetworkManager waits before reporting the network online - see
  # modules/nixos/wait-online.nix.
  cg.wait-online = {
    enable = true;
    interfaces = [ "eno1" ];
  };

  # Enable hardware acceleration for transcoding (Intel Quick Sync)
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver # VAAPI driver for newer Intel GPUs
      intel-vaapi-driver # VAAPI driver for older Intel GPUs
      vpl-gpu-rt # Intel Video Processing Library
      intel-compute-runtime # OpenCL support
    ];
  };

  # Require password for sudo (default), or if you want passwordless sudo for wheel:
  # security.sudo.wheelNeedsPassword = false;

  # ============================================================================
  # Environment
  # ============================================================================
  # The editor variables are in profiles/common.nix; this one is about the GPU
  # above it.
  environment.sessionVariables = {
    # Help applications find VA-API drivers
    LIBVA_DRIVER_NAME = "iHD";
  };

  # ============================================================================
  # Nix builds
  # ============================================================================
  # afk-agent's gate builds every check and host here, VM tests included (up to
  # 4G of guest each), and the daemon's defaults would run twelve of them at
  # once with no ceiling. Builds are bounded instead, at the cost of time: one
  # derivation at a time on a third of the cores, squeezed into swap above
  # `MemoryHigh` and killed at `MemoryMax` - which fails that build, not the
  # host. With the agent's own 6G and the services' ~5G, that fits in 15G of
  # RAM. The weight keeps Jellyfin and the rest first in line for the CPU.
  nix.settings = {
    max-jobs = 1;
    cores = 4;
  };
  systemd.services.nix-daemon.serviceConfig = {
    MemoryHigh = "4G";
    MemoryMax = "6G";
    CPUWeight = 20;
  };

  # ============================================================================
  # Swap
  # ============================================================================
  # Swapfile on the OS disk (ext4), NOT on ZFS to avoid deadlocks.
  swapDevices = [
    {
      device = "/swapfile";
      size = 16384; # MB (16 GB)
    }
  ];

  # ============================================================================
  # System Packages
  # ============================================================================
  # The server package set is in profiles/server.nix. Only this host owns the
  # tunnel, so only this host needs the client.
  environment.systemPackages = [ pkgs.cloudflared ];

  # ============================================================================
  # System Version
  # ============================================================================
  system.stateVersion = "24.11";
}
