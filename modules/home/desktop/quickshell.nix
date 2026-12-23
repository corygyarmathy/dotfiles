# The Quickshell desktop shell
{
  config,
  osConfig,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.quickshell;

  theme = pkgs.writeText "Theme.qml" (
    import ../../../lib/quickshell-theme.nix {
      inherit lib;
      fonts.monospace = osConfig.stylix.fonts.monospace.name;
    }
  );

  shellConfig = pkgs.runCommand "quickshell-desktop" { } ''
    cp -r ${../../../configs/quickshell} $out
    chmod -R u+w $out
    install -Dm444 ${theme} $out/theme/Theme.qml
  '';
in
{
  options.cg.home.quickshell.enable = lib.mkEnableOption "Quickshell desktop shell";

  config = lib.mkIf cfg.enable {
    programs.quickshell = {
      enable = true;
      configs.desktop = shellConfig;
      activeConfig = "desktop";
      systemd = {
        enable = true;
        target = "graphical-session.target";
      };
    };

    systemd.user.services.quickshell.Unit = {
      PartOf = [ "graphical-session.target" ];
      # The unit names its config by name, so without this a rebuild would
      # change the config and leave the old bar running.
      X-Restart-Triggers = [ "${shellConfig}" ];
    };
  };
}
