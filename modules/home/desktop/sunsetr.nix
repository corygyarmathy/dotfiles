# Night light that follows the sun
#
# The colour temperature moves in steps too small to see while the sun goes
# from 10 degrees above the horizon to 2 below it, and back again at sunrise.
# In Perth that takes about an hour, at a time that shifts with the season.
{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.sunsetr;

  # The external monitors' brightness follows the same sun.
  inherit (osConfig.cg.ddc) location;

  # The nearest to an unfiltered screen that sunsetr's formula gets. At 6500 it
  # still takes 2% off blue.
  day = 6600;
  night = 3800;

  settings =
    temperatures:
    (pkgs.formats.toml { }).generate "sunsetr.toml" (
      {
        backend = "hyprland";
        transition_mode = "geo";
        inherit (location) latitude longitude;
        # Brightness belongs to cg.ddc and the backlight.
        day_gamma = 100;
        night_gamma = 100;
      }
      // temperatures
    );

  files = {
    "sunsetr/sunsetr.toml" = settings {
      day_temp = day;
      night_temp = night;
    };
    # What the desktop shell's switch selects. They keep to the sun's schedule
    # and only ignore it for the colour, so that sunsetr still reports day and
    # night and the shell can tell when to go back to the schedule.
    "sunsetr/presets/neutral/sunsetr.toml" = settings {
      day_temp = day;
      night_temp = day;
    };
    "sunsetr/presets/warm/sunsetr.toml" = settings {
      day_temp = night;
      night_temp = night;
    };
  };
in
{
  options.cg.home.sunsetr.enable = lib.mkEnableOption "night light that follows the sun";

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = location != null;
        message = "cg.home.sunsetr needs cg.ddc.location to know where the sun is.";
      }
    ];

    home.packages = [ pkgs.sunsetr ];

    xdg.configFile = lib.mapAttrs (_: source: { inherit source; }) files;

    systemd.user.services.sunsetr = {
      Unit = {
        Description = "Night light that follows the sun";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
        X-Restart-Triggers = map toString (lib.attrValues files);
      };
      Service = {
        ExecStart = lib.getExe pkgs.sunsetr;
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };
}
