# Waybar modifier key indicator
#
# Displays colored symbols on the Waybar when modifier keys are held.
# Designed for home-row mod feedback on the ZSA Voyager, but works with
# any keyboard that sends standard modifier keycodes via evdev.
#
# Prerequisites:
#   - User must be in the 'input' group to read /dev/input/* devices
#   - Waybar config.jsonc must include the custom module (see below)
#
# Waybar config.jsonc — add to your "modules-right" (or wherever you prefer):
#
#   "modules-right": ["custom/modifiers", ...],
#
#   "custom/modifiers": {
#     "exec": "waybar-mod-indicator",
#     "return-type": "json",
#     "tooltip": true
#   }
#
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.waybar.modifiers;

  held-modifiers = pkgs.held-modifiers or (pkgs.callPackage ../../../packages/held-modifiers { });

  # The fifth place Kanagawa was not. This module emits pango markup, so its
  # colours cannot come from style.css - and being out of CSS's reach, it had
  # kept a hand-written *Rose Pine* palette from before the machine was
  # themed, which nothing on the bar has matched for a long time. The colours
  # come from lib/kanagawa-wave.nix and are interpolated below.
  palette = import ../../../lib/kanagawa-wave.nix { inherit lib; };
  inherit (palette) roles;

  # In the order held-modifiers prints them, which is the order they are drawn.
  # Four roles chosen to stay apart at a glance on a dark bar.
  waybar-mod-indicator = pkgs.writeShellScriptBin "waybar-mod-indicator" ''
    ${held-modifiers}/bin/held-modifiers | while read -r line; do
      text="" names=""
      for mod in $line; do
        case $mod in
          super) colour="${roles.secondary}" symbol=M name=Super ;;
          alt) colour="${roles.warning}" symbol=A name=Alt ;;
          ctrl) colour="${roles.accent}" symbol=C name=Ctrl ;;
          shift) colour="${roles.danger-bright}" symbol=S name=Shift ;;
          *) continue ;;
        esac
        text="$text''${text:+  }<span color='$colour' font_weight='bold'>$symbol</span>"
        names="$names''${names:+ + }$name"
      done
      if [ -n "$text" ]; then
        printf '{"text": "%s", "class": "active", "tooltip": "%s"}\n' "$text" "$names"
      else
        echo '{"text": "", "class": "inactive", "tooltip": "No modifiers"}'
      fi
    done
  '';

in
{
  options.cg.home.waybar.modifiers.enable =
    lib.mkEnableOption "Waybar modifier key indicator for home-row mods";

  config = lib.mkIf cfg.enable {
    home.packages = [ waybar-mod-indicator ];

    xdg.configFile."waybar/modifiers.css".text = ''
      /* Modifier key indicator — home-row mod feedback */

      #custom-modifiers {
        font-family: monospace;
        font-size: 13px;
        padding: 0 8px;
        min-width: 0;
        /* No transition — feedback must be instant */
        transition: none;
      }

      #custom-modifiers.inactive {
        /* Collapse when no modifiers held */
        padding: 0;
        margin: 0;
        min-width: 0;
      }

      #custom-modifiers.active {
        padding: 0 8px;
      }
    '';
  };
}
