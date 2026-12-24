# Which modifier keys are held, printed one line for each change. Both desktop
# shells read it.
{
  lib,
  writeShellApplication,
  python3,
}:
let
  python = python3.withPackages (ps: [ ps.evdev ]);
in
writeShellApplication {
  name = "held-modifiers";

  text = ''
    exec ${python}/bin/python3 ${./held-modifiers.py}
  '';

  meta = {
    description = "Print the modifier keys being held, one line for each change";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "held-modifiers";
  };
}
