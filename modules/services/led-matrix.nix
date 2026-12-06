# HUB75 RGB LED panels behind a ColorLight receiver card (5A-75B), driven over
# raw Ethernet by matrix-display's frame sink (ADR 0013).
#
# The module owns what is the same whatever is shown: the panels' geometry,
# the Ethernet port the card hangs off, and a confined unit to run the sink
# in. The sink takes frames from an unprivileged renderer over the unit's
# socket and is the only process that sends to the card (ADR 0011).
#
# SOCKET. systemd creates the socket and hands it to the sink, which never
# makes one itself, so who may send frames is decided here: root and the
# `socket.group`, through the socket's mode. A `command` other than the sink
# ignores the socket.
#
# THE PORT. The card plugs straight into `interface`, which carries nothing
# else: no address, no DHCP, no IPv6, so the only frames on the wire are the
# card's. NetworkManager leaves it alone, and the unit brings the link up
# before the sink starts. The card is configured once, from LEDVision, and
# keeps its settings; nothing here writes them.
#
# PRIVILEGES. The sink needs CAP_NET_RAW to open its packet socket, and
# nothing else. It runs as `led-matrix` with that one capability ambient, and
# drops it (capset) once the socket is open.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.service.led-matrix;

  sinkFlags = [
    "--interface=${cfg.interface}"
    "--panel-width=${toString cfg.panelWidth}"
    "--panel-height=${toString cfg.panelHeight}"
    "--panels=${toString cfg.panels}"
  ]
  ++
    lib.optional (cfg.panelOrder != null)
      "--panel-order=${lib.concatMapStringsSep "," toString cfg.panelOrder}"
  ++ [
    "--refresh-hz=${toString cfg.refreshHz}"
  ];
in
{
  options.cg.service.led-matrix = {
    enable = lib.mkEnableOption "RGB LED panels behind a ColorLight receiver card on an Ethernet port";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.matrix-display-sink;
      defaultText = lib.literalExpression "pkgs.matrix-display-sink";
      description = ''
        The frame sink. `pkgs.matrix-display-sink` comes from matrix-display's
        overlay, in this flake's overlays.
      '';
    };

    command = lib.mkOption {
      type = lib.types.nonEmptyListOf lib.types.str;
      default = [ (lib.getExe cfg.package) ];
      defaultText = lib.literalExpression "[ (lib.getExe cfg.package) ]";
      description = ''
        Program and arguments to run, with the sink's flags appended. The
        default is the frame sink, which shows nothing until a renderer
        connects to `socket.path`. Anything else stands in for it, as the
        matrix-display check's fake sink does.
      '';
    };

    socket = {
      path = lib.mkOption {
        type = lib.types.path;
        default = "/run/led-matrix/frames.sock";
        readOnly = true;
        description = "Where a renderer connects to send the sink frames.";
      };

      group = lib.mkOption {
        type = lib.types.str;
        default = "led-matrix";
        readOnly = true;
        description = ''
          Group allowed to connect to `socket.path`. A renderer's unit joins
          it (for example through `SupplementaryGroups`).
        '';
      };
    };

    interface = lib.mkOption {
      type = lib.types.str;
      example = "end0";
      description = ''
        The Ethernet port the card is plugged into, at gigabit. The module
        takes it over: it gets no address and carries nothing else.
      '';
    };

    panelWidth = lib.mkOption {
      type = lib.types.ints.positive;
      default = 64;
      description = "Columns of one panel.";
    };

    panelHeight = lib.mkOption {
      type = lib.types.ints.positive;
      default = 64;
      description = "Rows of one panel.";
    };

    panels = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = ''
        Panels in a row, one on each of the card's ports from J1. The
        renderer sees one strip `panels * panelWidth` wide.
      '';
    };

    panelOrder = lib.mkOption {
      type = lib.types.nullOr (lib.types.listOf lib.types.ints.positive);
      default = null;
      example = [
        3
        1
        4
        2
      ];
      description = ''
        The card's port (J1 = 1) of each panel, left to right, for panels
        not hung in port order. `null` is J1 leftmost, then J2, and so on.
      '';
    };

    refreshHz = lib.mkOption {
      type = lib.types.ints.between 1 1000;
      default = 100;
      description = ''
        Frames a second the sink sends the card, each dithered afresh, so
        dark gradients don't band.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    networking.networkmanager.unmanaged = [ "interface-name:${cfg.interface}" ];
    networking.dhcpcd.denyInterfaces = [ cfg.interface ];
    # No link-local address, router solicitations or MLD reports on the
    # card's wire. systemd's udev rules apply this when the port appears.
    boot.kernel.sysctl."net.ipv6.conf.${cfg.interface}.disable_ipv6" = 1;

    users.users.led-matrix = {
      isSystemUser = true;
      group = "led-matrix";
    };
    users.groups.led-matrix = { };

    # A connection socket-activates the service, which also starts at boot
    # (below) so the card is sent black rather than left holding a frame.
    systemd.sockets.led-matrix = {
      description = "RGB LED matrix frame socket";
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenSequentialPacket = cfg.socket.path;
        SocketUser = "root";
        SocketGroup = cfg.socket.group;
        SocketMode = "0660";
      };
    };

    systemd.services.led-matrix = {
      description = "RGB LED matrix display";
      wantedBy = [ "multi-user.target" ];
      requires = [ "led-matrix.socket" ];
      after = [ "led-matrix.socket" ];

      serviceConfig = {
        # `+`: as root and outside the sandbox, which the sink can't.
        ExecStartPre = "+${lib.getExe' pkgs.iproute2 "ip"} link set dev ${cfg.interface} up";
        ExecStart = lib.escapeShellArgs (cfg.command ++ sinkFlags);
        Restart = "on-failure";
        RestartSec = "5s";

        User = "led-matrix";
        Group = "led-matrix";
        AmbientCapabilities = [ "CAP_NET_RAW" ];
        CapabilityBoundingSet = [ "CAP_NET_RAW" ];
        NoNewPrivileges = true;

        # The host's network namespace, for the card's port, but only packet
        # sockets on it: no IP at all.
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_PACKET"
        ];
        IPAddressDeny = "any";

        PrivateDevices = true;
        DevicePolicy = "closed";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        RemoveIPC = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        # Not ~@privileged, which holds capset, which the sink drops its
        # capability with.
        SystemCallFilter = [
          "@system-service"
          "~@resources"
        ];
        UMask = "0077";
      };
    };
  };
}
