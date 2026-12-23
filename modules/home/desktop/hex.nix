# Hex voice dictation
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.hex;
in
{
  options.cg.home.hex.enable = lib.mkEnableOption "Hex voice dictation" // {
    description = ''
      Install Hex and run it as a user service for the graphical session.
      Its shortcuts reach it through the GlobalShortcuts portal, so they are
      bound in configs/hypr/binds.lua, not in Hex.
    '';
  };

  config = lib.mkIf cfg.enable {
    # Kept on PATH for the `hex` control commands (status, settings, window).
    home.packages = [ pkgs.anomaly-hex ];

    # A unit, not Hex's own "Launch at Login" (which leans on the Background
    # portal Hyprland lacks) and not an autostart.lua line: see that file.
    # `hex service` is the entry point Hex provides for systemd; it runs
    # without opening the window, and `hex` (or `hex window`) opens it.
    systemd.user.services.hex = {
      Unit = {
        Description = "Hex voice dictation";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        ExecStart = "${pkgs.anomaly-hex}/bin/hex service";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
