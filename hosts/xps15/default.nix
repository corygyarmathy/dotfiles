# XPS 15 9500 - Main host configuration
{
  inputs,
  config,
  lib,
  pkgs,
  pkgs-stable,
  ...
}:
{
  imports = [
    # Hardware configuration
    ./hardware.nix

    # Quirks for this exact machine, from nixos-hardware
    inputs.hardware.nixosModules.dell-xps-15-9500-nvidia

    # What it costs to be a machine in this fleet, and to be one someone sits
    # in front of. Decisions rather than options - see profiles/common.nix.
    ../../profiles/common.nix
    ../../profiles/workstation.nix

    # NixOS modules
    ../../modules/nixos
  ];

  # ============================================================================
  # Module Toggles
  # ============================================================================
  cg = {
    hyprland.enable = true;
    nvidia = {
      enable = true;
      driverPackage = "production";
    };
    stylix.enable = true;
    ddc.enable = true;
    ergodox.enable = true;
    sops-nix.enable = true;
    wireless = {
      enable = true;
      networks = [
        "Wireless"
      ];
    };
    # Follows the promoted `deploy` ref like the servers, but never switches on
    # its own - it builds in the background and waits to be clicked (ADR 0001).
    #
    # Uncommitted local config is therefore no longer picked up automatically;
    # `sudo nixos-rebuild switch --flake .#xps15` is the path for that.
    auto-upgrade = {
      enable = true;
      firmware.enable = true;
    };
    # Cheap here, and this is the machine most likely to be handed a
    # half-finished configuration - it is the one built from a working tree
    # rather than only from a revision CI has proven.
    boot-counting.enable = true;
    firewall = {
      enable = true;
      # allowedTCPPorts = [ 9000 ];
      # presets.development = true;
    };
    ssh-hardening = {
      enable = true;
      passwordAuthentication = false;
      authorizedKeys = [
        # Public host ssh keys allowed access
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGN2/Vvyb3abKAxdCYt9pxGgOho5uqtNzhpXVxGVw1gq coryg@xps15"
      ];
    };
    kernel-hardening = {
      enable = true;
      level = "desktop";
    };
    apparmor.enable = true;
    ddc = {
      location = {
        latitude = -31.98; # Your latitude
        longitude = 115.87; # Your longitude
      };
      monitors = {
        dellUltrawide.serial = "1Y9Q5T2";
        dellSecondary = {
          serial = "X48H66CQ0D1L";
          offset = -5;
        };
      };
    };
  };

  # ============================================================================
  # Nix Substituters
  # ============================================================================
  # rpi01's vendor kernel and firmware come prebuilt from nixos-raspberrypi's
  # cache. Without it a local build of rpi01 - the SD image, a deploy-rs push -
  # compiles that kernel under emulation, which takes hours. rpi01 and CI
  # trust the same cache.
  nix.settings = {
    substituters = [ "https://nixos-raspberrypi.cachix.org" ];
    trusted-public-keys = [
      "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
    ];
  };

  # ============================================================================
  # Boot Configuration
  # ============================================================================
  # The loader is systemd-boot (cg.systemd-boot, in hardware.nix); what is here
  # is specific to this machine.
  boot = {
    # Builds rpi01 (aarch64-linux) here, under QEMU user emulation: its SD
    # image, and the closures deploy-rs pushes to it. Most of it substitutes
    # (see the nixos-raspberrypi cache above); only this flake's own
    # derivations actually run emulated.
    binfmt.emulatedSystems = [ "aarch64-linux" ];
    kernelPackages = pkgs.linuxPackages_latest;
    # Note: acpi_rev_override is handled by nixos-hardware dell-xps-15-9500 module
    # WiFi power save fix (https://bugzilla.kernel.org/show_bug.cgi?id=213381)
    extraModprobeConfig = ''
      options iwlwifi power_save=1
    '';
    # The fleet default (modules/nixos/systemd-boot.nix) keeps 10 generations, but this
    # machine's ESP is 511M and each generation's initrd is ~48M, so 10 leaves
    # /boot at ~83% used and close enough to overflow that it already did once
    # (Sep 2026). 6 keeps the same rollback depth boot-counting and
    # upgrade-verify actually reach back for while leaving comfortable headroom.
    loader.systemd-boot.configurationLimit = lib.mkForce 6;
  };

  # ============================================================================
  # Hardware Services
  # ============================================================================

  # Thermal management (XPS 15 9500 specific config)
  # Using custom thermald config for better thermal control
  services.thermald = {
    enable = true;
    configFile = ./thermald-conf.xml;
  };

  # Laptop power profiles (better battery life)
  # Just enabling the option configures sensible defaults
  # Active profile available on DBus power profile interface
  services.tlp.enable = true;
  # The power-profiles-daemon interface, which lets the desktop read and change
  # the profile without root.
  services.tlp.pd.enable = true;
  # TLP asks for "low-power", which this firmware does not have, so power saver
  # would leave it on whatever it was using before.
  services.tlp.settings.PLATFORM_PROFILE_ON_SAV = "quiet";
  # The battery, for the Quickshell bar. Waybar reads it from the kernel itself.
  services.upower.enable = true;

  # Thunderbolt support
  services.hardware.bolt.enable = true;

  # Let a keyboard on the dock (CalDigit TS3 Plus) wake the laptop. Linux powers
  # down the PCIe bridges above the dock's USB controllers during sleep, and the
  # key press never gets through. Forbidding D3cold on the controllers makes the
  # kernel keep every bridge above them on. The kernel already enables wake on
  # keyboards and USB controllers.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="pci", ATTR{class}=="0x0c0330", ATTR{subsystem_vendor}=="0x1ab6", ATTR{d3cold_allowed}="0"
  '';

  # logind calls the laptop docked only while an external display is up, so
  # replugging the dock with the lid shut suspended it again seconds later. On
  # AC, leave suspending to hypridle's timeout. On battery the lid still
  # suspends.
  services.logind.settings.Login.HandleLidSwitchExternalPower = "ignore";

  # Touchpad (handled by nixos-hardware common-pc-laptop but we ensure it's enabled)
  services.libinput.enable = true;

  # Bluetooth
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
    settings.General.Enable = "Source,Sink,Media,Socket";
  };
  # No blueman-applet, on purpose: the bluetooth-menu owns connect/disconnect
  # and rofi is the menu system, so the applet was rejected as the UI.
  # The blueman *package* is carried by the bluetooth-menu module instead of
  # the host's package list, so the pairing flow that menu should not attempt
  # stays one keystroke away in blueman-manager and the package gains the
  # purpose the "half-installed" state never had.
  services.blueman.enable = false;

  # Logitech wireless devices
  programs.solaar.enable = true;

  # ============================================================================
  # Services
  # ============================================================================
  # Audio, printing, dbus, USB auto-mounting, the GnuPG agent and nix-ld are in
  # profiles/workstation.nix. What is left here is what this machine is for.

  # Firmware updates
  services.fwupd.enable = true;

  # OneDrive sync. The module starts a client for every user who gets a systemd
  # user manager, which includes the greeter's account (#482).
  services.onedrive.enable = true;
  systemd.user.services.onedrive-launcher.unitConfig.ConditionUser = "coryg";
  systemd.user.services."onedrive@" = {
    unitConfig.ConditionUser = "coryg";
    # What the client exits with when it needs a --resync. It asks for one after
    # a filter change and does nothing until then, so restarting it is no use.
    serviceConfig.RestartPreventExitStatus = [ 78 ];
  };

  # SSH server
  services.openssh.enable = true;

  # ============================================================================
  # Virtualisation
  # ============================================================================
  virtualisation.docker.enable = true;

  # ============================================================================
  # Programs
  # ============================================================================

  # kdeconnect - also opens firewall ports
  programs.kdeconnect.enable = true;

  # Gaming
  programs.steam = {
    enable = true;
    gamescopeSession.enable = true;
  };
  programs.gamemode.enable = true;

  # ============================================================================
  # Environment
  # ============================================================================
  # The editor variables are in profiles/common.nix; these are about what this
  # machine is used for.
  environment.sessionVariables = {
    DOTNET_ROOT = "${pkgs.dotnet-sdk_8}";
    PATH = "$PATH:$HOME/go/bin";
    STEAM_EXTRA_COMPAT_TOOLS_PATHS = "\${HOME}/.steam/root/compatibilitytools.d";
  };

  # ============================================================================
  # System Packages
  # ============================================================================
  environment.systemPackages = with pkgs; [
    # System utilities
    gnome-firmware
    glib
    dconf
    xdg-utils
    libsmbios # Dell-specific BIOS utilities (fan control, etc.)
    dmidecode

    # USB utilities
    usbutils
    udiskie
    udisks

    # Gaming
    protonup-ng
  ];

  # Fonts
  fonts.packages = with pkgs; [
    font-awesome
  ];

  # ============================================================================
  # Users
  # ============================================================================
  # The account itself is in profiles/common.nix and its networkmanager group in
  # profiles/workstation.nix. These three groups exist because of the toggles
  # above, so they belong beside them.
  users.users.coryg.extraGroups = [
    "i2c" # for ddcutil (cg.ddc)
    "docker"
    "input" # for evdev keyboard monitoring (cg.ergodox)
    "dialout" # for flashing ESP32 boards over USB serial
  ];

  # Home-manager configuration for this user
  home-manager.users.coryg = import ./home.nix;

  # ============================================================================
  # System Version
  # ============================================================================
  # https://nixos.wiki/wiki/FAQ/When_do_I_update_stateVersion
  system.stateVersion = "24.11";
}
