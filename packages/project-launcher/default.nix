# project-launcher: a Hyprland-aware project workspace manager.
#
# Discovers projects under configured directories, opens a rofi picker, and
# either creates a new named Hyprland workspace (pre-seeded with nvim and a
# terminal) or switches to an existing one. Also streams JSON updates to
# waybar so the bar can show the active project.
#
# Runtime dependencies (rofi-menu, hyprctl, ghostty, nvim, notify-send) are
# NOT declared as buildInputs because they are invoked by name from the user's environment
# rather than wrapped paths. This keeps the binary portable across hosts
# that may have slightly different versions of those tools.
#
# The picker calls `rofi-menu` rather than `rofi`: one
# wrapper is the way every list on this
# desktop is presented, so that they cannot drift into looking like four
# different menus. modules/home/desktop/rofi.nix installs it.
{
  lib,
  buildGoModule,
  neovim-unwrapped,
  util-linux,
}:

buildGoModule {
  pname = "project-launcher";
  version = "0.1.0";

  src = ./.;

  # No external Go dependencies — stdlib only.
  #
  # This is load-bearing for .github/dependabot.yml, which has a dormant `gomod`
  # entry pointed here. The moment this program gains its first dependency,
  # vendorHash stops being null, and a Dependabot go.mod/go.sum bump will produce
  # a PR that looks clean and fails `nix build` — it has no idea the hash exists.
  # The gate catches it, so it cannot land broken, but the fix is to give this
  # package a `passthru.updateScript` that bumps the module and regenerates the
  # hash, and let package-update.yml own it instead of Dependabot.
  vendorHash = null;

  # The tests ask a real Neovim to quit.
  nativeCheckInputs = [
    neovim-unwrapped
    util-linux # script
  ];

  meta = {
    description = "Hyprland project workspace launcher with rofi and waybar integration";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "project-launcher";
  };
}
