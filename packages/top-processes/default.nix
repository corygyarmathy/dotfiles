# The programs using the most memory and processor time, for the system panel.
{
  lib,
  writeShellApplication,
  python3,
}:
writeShellApplication {
  name = "top-processes";

  text = ''
    exec ${python3}/bin/python3 ${./top-processes.py}
  '';

  meta = {
    description = "Print the programs using the most memory and processor time as JSON lines";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "top-processes";
  };
}
