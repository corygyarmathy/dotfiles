# checks/led-matrix.nix
#
# rpi01's LED matrix unit, as evaluated. Not a VM: a VM has no ColorLight card
# on its port, and what can go wrong silently is in the generated
# configuration. A sink with more than CAP_NET_RAW, or with IP on the card's
# port, still lights the panels; so does a port NetworkManager is running
# DHCP on, until it fights the card for the link. Nor does a socket anyone can
# write to show as a failure: the panels would show whatever a legitimate
# renderer sends, and so would anything else on the host (ADR 0011).
#
# The renderer is here too, for the one thing about it a VM cannot show:
# rpi01's location secret is read at run time, from outside the store. The
# repo is public and the location is not, so a regression there would publish
# it through the binary cache. Its behaviour is ./matrix-display.nix.
{
  lib,
  pkgs,
  self,
}:
let
  rpi01 = self.nixosConfigurations.rpi01;

  cfg = rpi01.config;
  unit = cfg.systemd.services.led-matrix.serviceConfig;
  socket = cfg.systemd.sockets.led-matrix.socketConfig;
  renderer = cfg.systemd.services.matrix-display.serviceConfig;

  expectations = {
    "runs the frame sink" = lib.hasPrefix (lib.getExe cfg.cg.service.led-matrix.package) unit.ExecStart;
    "listens on the frame socket" = socket.ListenSequentialPacket == "/run/led-matrix/frames.sock";
    "socket owned by root" = socket.SocketUser == "root";
    "socket group is led-matrix" = socket.SocketGroup == "led-matrix";
    "socket mode is 0660" = socket.SocketMode == "0660";
    "socket starts at boot" = lib.elem "sockets.target" cfg.systemd.sockets.led-matrix.wantedBy;
    "runs as led-matrix" = unit.User == "led-matrix";
    "holds only CAP_NET_RAW" =
      unit.CapabilityBoundingSet == [ "CAP_NET_RAW" ] && unit.AmbientCapabilities == [ "CAP_NET_RAW" ];
    "sends on end0" = lib.hasInfix "--interface=end0" unit.ExecStart;
    "four 64x64 panels" =
      lib.hasInfix "--panel-width=64" unit.ExecStart
      && lib.hasInfix "--panel-height=64" unit.ExecStart
      && lib.hasInfix "--panels=4" unit.ExecStart;
    "panels in port order" = !(lib.hasInfix "--panel-order" unit.ExecStart);
    "only packet and unix sockets" =
      unit.RestrictAddressFamilies == [
        "AF_UNIX"
        "AF_PACKET"
      ];
    "no IP" = unit.IPAddressDeny == "any";
    "NetworkManager leaves end0 alone" =
      lib.elem "interface-name:end0" cfg.networking.networkmanager.unmanaged;
    "no IPv6 on end0" = cfg.boot.kernel.sysctl."net.ipv6.conf.end0.disable_ipv6" or null == 1;
    "/dev/mem stays strict" = !(lib.elem "iomem=relaxed" cfg.boot.kernelParams);
    "keeps kernel tunables read-only" = unit.ProtectKernelTunables;
    "the renderer reads its location from sops" =
      renderer.LoadCredential == [ "location:${cfg.sops.secrets."matrix-display/location".path}" ];
    "the renderer is on the PATH" =
      lib.elem cfg.cg.service.matrix-display.package cfg.environment.systemPackages;
    "the renderer has no capabilities" = renderer.CapabilityBoundingSet == "";
    "the renderer can reach the socket" = lib.elem socket.SocketGroup renderer.SupplementaryGroups;
  };

  wrong = lib.concatStringsSep ", " (lib.attrNames (lib.filterAttrs (_: ok: !ok) expectations));
in
pkgs.runCommand "check-led-matrix" { inherit wrong; } ''
  if [ -n "$wrong" ]; then
    echo "FAIL: rpi01's led-matrix configuration is wrong: $wrong" >&2
    exit 1
  fi
  touch "$out"
  echo "ok: led-matrix"
''
