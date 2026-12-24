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
      fonts = lib.mapAttrs (_: font: font.name) { inherit (osConfig.stylix.fonts) monospace sansSerif; };
    }
  );

  shellConfig = pkgs.runCommand "quickshell-desktop" { } ''
    cp -r ${../../../configs/quickshell} $out
    chmod -R u+w $out
    install -Dm444 ${theme} $out/theme/Theme.qml
    # Blurred and small, because the lock screen has to appear at once and
    # reading the full wallpaper takes longer than everything else it does.
    ${lib.getExe pkgs.imagemagick} ${osConfig.stylix.image} \
      -resize 640x -blur 0x6 -modulate 45 $out/lock/background.jpg
  '';

  held-modifiers = pkgs.held-modifiers or (pkgs.callPackage ../../../packages/held-modifiers { });

  top-processes = pkgs.top-processes or (pkgs.callPackage ../../../packages/top-processes { });

  keybind-sheet = pkgs.keybind-sheet or (pkgs.callPackage ../../../packages/keybind-sheet { });

  # Only the pairing window. The whole package would also bring its applet,
  # which starts itself.
  blueman-manager = pkgs.runCommand "blueman-manager" { } ''
    mkdir -p $out/bin
    ln -s ${pkgs.blueman}/bin/blueman-manager $out/bin/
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

    home.packages = [
      blueman-manager
      held-modifiers
      keybind-sheet.parse # the launcher's list of keybinds
      pkgs.btop # opened from the system panel
      pkgs.libnotify # notify-send
      pkgs.wl-clipboard # wl-copy, for what the launcher copies
      top-processes
    ];

    systemd.user.services.quickshell.Unit = {
      PartOf = [ "graphical-session.target" ];
      # The unit names its config by name, so without this a rebuild would
      # change the config and leave the old bar running.
      X-Restart-Triggers = [ "${shellConfig}" ];
    };
  };
}
