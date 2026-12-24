# Herdr, a terminal workspace manager for AI coding agents
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.herdr;
in
{
  options.cg.home.herdr.enable = lib.mkEnableOption "Herdr terminal workspace manager";

  config = lib.mkIf cfg.enable {
    # Read-only, so a change made in Herdr's settings screen is not kept.
    # force = true replaces the file Herdr wrote before this one was managed.
    xdg.configFile."herdr/config.toml" = {
      source = ../../../configs/herdr/config.toml;
      force = true;
    };

    home.packages = [ pkgs.herdr ];
  };
}
