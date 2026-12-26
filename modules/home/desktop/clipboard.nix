# Clipboard history.
#
# Two daemons and one menu. cliphist stores the history, in memory only, so it
# ends with the login session. It does skip offers that carry the secret hint,
# but a browser extension cannot set that hint and a terminal never does, so
# expect secrets in the history. wl-clip-persist keeps the current selection
# alive beyond the window that copied it - the papercut that fires several
# times a day. The menu is SUPER+SHIFT+V. See packages/clipboard-menu.
#
# History length is cliphist's own default (-max-items 500, which the
# home-manager service sets) and has not been argued with; a number nobody
# has a reason for is a number nobody should choose.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.clipboard;

  clipboard-menu = pkgs.clipboard-menu or (pkgs.callPackage ../../../packages/clipboard-menu { });
in
{
  options.cg.home.clipboard.enable =
    lib.mkEnableOption "Clipboard history (cliphist + wl-clip-persist)";

  config = lib.mkIf cfg.enable {
    services.cliphist.enable = true;
    services.wl-clip-persist.enable = true;

    # Linked rather than set with -db-path, which every reader of the history
    # would have to be given too. L+ also deletes a history left on disk.
    systemd.user.tmpfiles.rules = [
      "d %t/cliphist 0700 - - -"
      "L+ %C/cliphist - - - - %t/cliphist"
    ];

    # The menu is the same toggle's other half: clipboard history without a
    # way to recall it is a store that only grows. In Quickshell the launcher
    # recalls it.
    home.packages = lib.optional config.cg.home.rofi.enable clipboard-menu;
  };
}
