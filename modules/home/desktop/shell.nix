# Which shell draws the desktop's surfaces.
#
# "quickshell" turns off only what the Quickshell shell already replaces, so
# the desktop is complete with either value. A tool moves into this file when
# its replacement lands. Everything is `mkDefault`, so a host can override one
# tool, and none of it applies to a machine without Hyprland.
{ config, lib, ... }:
let
  classic = lib.mkDefault (config.cg.home.desktop.shell == "classic");
in
{
  options.cg.home.desktop.shell = lib.mkOption {
    type = lib.types.enum [
      "classic"
      "quickshell"
    ];
    default = "classic";
    description = "The desktop shell: waybar and its companions, or Quickshell.";
  };

  config = lib.mkIf config.cg.home.hyprland.enable {
    cg.home = {
      quickshell.enable = lib.mkDefault (config.cg.home.desktop.shell == "quickshell");
      # hyprlock stays on beside it, as the fallback.
      quickshell-lock.enable = lib.mkDefault (config.cg.home.desktop.shell == "quickshell");

      waybar = {
        enable = classic;
        ddc.enable = classic;
        media.enable = classic;
        modifiers.enable = classic;
      };
      auto-upgrade-desktop.enable = classic;
      failed-units.enable = classic;

      network-menu.enable = classic;
      bluetooth-menu.enable = classic;
      audio-menu.enable = classic;

      dunst.enable = classic;
      dnd.enable = classic;

      swayosd.enable = classic;

      rofi.enable = classic;
      power-menu.enable = classic;
      keybind-sheet.enable = classic;
    };

    # With none, notifications are lost without a word. With two, whichever
    # starts first gets them.
    assertions = [
      {
        assertion =
          lib.count lib.id [
            config.cg.home.quickshell.enable
            config.services.dunst.enable
            config.services.mako.enable
            config.services.swaync.enable
          ] == 1;
        message = "The desktop needs exactly one notification daemon: Quickshell, or dunst with the classic shell.";
      }
    ];
  };
}
