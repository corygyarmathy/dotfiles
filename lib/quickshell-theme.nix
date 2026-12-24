# The Quickshell theme: lib/kanagawa-wave.nix and lib/geometry.nix as one QML
# singleton. No other QML file names a colour or a length.
#
# Unlike the palette's other renderers this has no checked-in copy, because
# configs/quickshell is only ever deployed through Nix.
{
  lib,
  fonts,
}:
let
  palette = import ./kanagawa-wave.nix { inherit lib; };
  geometry = import ./geometry.nix;

  # bg-base -> bgBase
  camel =
    name:
    let
      words = lib.splitString "-" name;
    in
    lib.head words + lib.concatMapStrings lib.toSentenceCase (lib.tail words);

  # The palette writes opacity last (#RRGGBBAA); QML reads it first.
  qmlColour =
    hex: if lib.stringLength hex == 9 then "#${lib.substring 7 2 hex}${lib.substring 1 6 hex}" else hex;

  property =
    type: name: value:
    "  readonly property ${type} ${name}: ${builtins.toJSON value}";
in
''
  // Generated from lib/kanagawa-wave.nix and lib/geometry.nix.
  pragma Singleton

  import QtQuick
  import Quickshell

  Singleton {
  ${lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: hex: property "color" (camel name) (qmlColour hex)) palette.roles
    ++ lib.mapAttrsToList (property "int") {
      inherit (geometry) bar icon;
      borderWidth = geometry.border;
      radiusSurface = geometry.radius.surface;
      radiusChip = geometry.radius.chip;
      space = geometry.space.unit;
      spaceHalf = geometry.space.half;
      spaceLoose = geometry.space.loose;
      textSmall = geometry.text.small;
      textDetail = geometry.text.detail;
      textBody = geometry.text.body;
      textClock = geometry.text.clock;
    }
    ++ lib.mapAttrsToList (property "string") {
      mono = fonts.monospace;
      sans = fonts.sansSerif;
      # Icons as wide as they are drawn. The plain variant claims one text
      # column for each, which puts wider icons off centre.
      icons = "${fonts.monospace} Propo";
    }
  )}
  }
''
