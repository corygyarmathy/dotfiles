# The login screen's colours, read back from a screenshot of a real console.
#
# Three things have to agree and none of them reports a disagreement: tuigreet
# drops a colour it cannot parse, the kernel replaces a colour it cannot draw,
# and the console palette arrives separately, as kernel parameters from stylix.
{ lib, ... }:
let
  inherit (import ../lib/kanagawa-wave.nix { inherit lib; }) roles;
in
{
  name = "greeter";
  extraPythonPackages = p: [ p.pillow ];

  nodes.machine =
    { inputs, ... }:
    {
      imports = [
        inputs.stylix.nixosModules.stylix
        ../modules/nixos/hyprland.nix
        ../modules/nixos/stylix.nix
      ];
      cg.hyprland.enable = true;
      cg.stylix.enable = true;
      # The test hands every machine a finished nixpkgs.
      stylix.overlays.enable = false;
    };

  testScript = ''
    import time
    from collections import Counter

    from PIL import Image

    ROLES = {
        "background": "${roles.bg-surface}",
        "text": "${roles.fg-primary}",
        "border": "${roles.border}",
        "prompt and action line": "${roles.info}",
    }


    def colours() -> dict[str, int]:
        machine.screenshot("greeter")
        data = Image.open(machine.out_dir / "greeter.png").convert("RGB").tobytes()
        pixels = Counter(zip(data[0::3], data[1::3], data[2::3]))
        return {"#%02X%02X%02X" % colour: count for colour, count in pixels.items()}


    machine.wait_for_unit("greetd.service")
    seen: dict[str, int] = {}
    for _ in range(60):
        seen = colours()
        # Boot messages share the background and the text, not the prompt.
        if ROLES["prompt and action line"] in seen:
            break
        time.sleep(1)
    print(f"on screen: {seen}")

    for part, colour in ROLES.items():
        assert colour in seen, f"{part} is not drawn in {colour}: {seen}"
    other = set(seen) - set(ROLES.values())
    assert not other, f"colours that are not the theme's: {other}"
  '';
}
