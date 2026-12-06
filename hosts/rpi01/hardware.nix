# Raspberry Pi 4 Model B, with a ColorLight 5A-75B on its Ethernet port.
#
# Board support comes from nvmd/nixos-raspberrypi rather than nixpkgs'
# generic aarch64 SD image: it ships the vendor kernel, firmware and device
# tree prebuilt, from nixos-raspberrypi.cachix.org, which `trusted-nix-caches`
# adds (ADR 0009). It was chosen for the GPIO matrix library the panels used
# to be driven by; the card needs nothing from it beyond a working gigabit
# port.
#
# POWER. The Pi runs from its own 5.1V USB-C supply, apart from the panels'
# 5V supplies.
{ nixos-raspberrypi, lib, ... }:
{
  imports = [
    # What nixos-raspberrypi's own `lib.nixosSystem` would add, taken as
    # modules so this host is still built by the flake's `mkHost` like the
    # others: `pkgs.rpi` and the kernel/firmware/bootloader overlays.
    nixos-raspberrypi.nixosModules.nixpkgs-rpi
    nixos-raspberrypi.lib.inject-overlays
    nixos-raspberrypi.nixosModules.trusted-nix-caches

    # Vendor kernel, firmware, and the Pi bootloader (U-Boot by default on a
    # Pi 4).
    nixos-raspberrypi.nixosModules.raspberry-pi-4.base

    # The SD card layout, kept permanently rather than only for the first
    # flash: it is what declares the root and firmware filesystems this host
    # runs from, and `system.build.sdImage` is how the card is made.
    nixos-raspberrypi.nixosModules.sd-image
  ];

  # The SD image pulls in nixpkgs' profiles/base.nix, which enables ZFS. Nothing
  # here uses it, and it would be an out-of-tree module compiled against the
  # vendor kernel - which no cache has prebuilt.
  boot.supportedFilesystems.zfs = lib.mkForce false;
}
