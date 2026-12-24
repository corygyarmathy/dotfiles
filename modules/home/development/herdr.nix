# Herdr, a terminal workspace manager for AI coding agents
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.herdr;
  workspaceTitlePlugin = pkgs.callPackage ../../../packages/herdr-opencode-workspace-title { };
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

    # Herdr owns ~/.config/herdr/plugins.json; link the local plugin through
    # its CLI on every activation (the link is an upsert of the manifest path).
    home.activation.herdrWorkspaceTitlePlugin = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      $DRY_RUN_CMD ${pkgs.herdr}/bin/herdr plugin link ${workspaceTitlePlugin} --enabled >/dev/null
    '';

    home.packages = [ pkgs.herdr ];
  };
}
