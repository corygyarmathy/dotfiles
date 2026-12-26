# Hyprland compositor - NixOS configuration
{
  inputs,
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.hyprland;

  inherit (import ../../lib/kanagawa-wave.nix { inherit lib; }) roles;

  # The console draws sixteen colours, which stylix fills from the same palette.
  # tuigreet accepts a hex, but the kernel then reduces it to a basic hue, which
  # makes most of Kanagawa white. So tuigreet is given the name of the slot that
  # holds the role's colour. It ignores a name it does not know, and
  # checks/greeter.nix is what notices.
  slotNames = [
    "black"
    "red"
    "green"
    "yellow"
    "blue"
    "magenta"
    "cyan"
    "gray"
    "darkgray"
    "lightred"
    "lightgreen"
    "lightyellow"
    "lightblue"
    "lightmagenta"
    "lightcyan"
    "white"
  ];
  slotOf =
    role:
    let
      hex = lib.toLower (lib.removePrefix "#" roles.${role});
      slot = lib.lists.findFirstIndex (
        colour: lib.toLower colour == hex
      ) (throw "tuigreet: no console colour holds the role ${role} (#${hex})") config.console.colors;
    in
    lib.elemAt slotNames slot;
  greeterTheme = lib.concatStringsSep ";" (
    lib.mapAttrsToList (part: role: "${part}=${slotOf role}") {
      text = "fg-primary";
      title = "fg-primary";
      border = "border";
      prompt = "info";
      action = "info";
    }
  );
in
{
  options.cg.hyprland.enable = lib.mkEnableOption "Hyprland compositor";

  config = lib.mkIf cfg.enable {
    programs.hyprland = {
      enable = true;
      xwayland.enable = true;
      withUWSM = true;
    };

    # Polkit is required for privilege escalation
    security.polkit.enable = true;

    # For the Quickshell lock screen. A fingerprint reader would hold up the
    # password until it gives up, because PAM asks for one after the other.
    security.pam.services.quickshell-lock.fprintAuth = false;

    # XDG portal for screen sharing, file picking, etc.
    xdg.portal = {
      enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    };

    # Minimal greeter — restarts on compositor crash. tuigreet stays although
    # stylix cannot theme it: regreet, which it can, needs a compositor of its
    # own, so every login would start one Wayland session to reach another.
    services.greetd = {
      enable = true;
      settings = {
        default_session = {
          command = lib.concatStringsSep " " (
            [
              "${pkgs.tuigreet}/bin/tuigreet --time --remember"
              "--sessions ${config.services.displayManager.sessionData.desktops}/share/wayland-sessions"
            ]
            # Without stylix the console keeps the kernel's own colours.
            ++ lib.optional (config.console.colors != [ ]) "--theme ${lib.escapeShellArg greeterTheme}"
          );
          user = "greeter";
        };
      };
    };

    # Suppress the default getty on TTY1 so greetd owns it cleanly
    systemd.services.greetd.serviceConfig = {
      Type = "idle"; # wait for boot to settle before showing the greeter
      StandardInput = "tty";
      StandardOutput = "tty";
      StandardError = "journal";
      TTYReset = true;
      TTYVHangup = true;
      TTYVTDisallocate = true;
    };

    # For Lua LSP stub files
    environment.pathsToLink = [ "/share/hypr" ];

    environment.systemPackages = with pkgs; [
      xdg-desktop-portal-hyprland
      egl-wayland
      tuigreet
    ];
  };
}
