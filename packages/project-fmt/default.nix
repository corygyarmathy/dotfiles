# project-fmt: format one file with the formatter its own project declares.
#
# What the editor and the opencode harness call after a save or an edit; see
# ADR 0008. nix is deliberately not a runtimeInput: it is the host's, the same
# one `nix fmt` would run under.
{
  writeShellApplication,
  coreutils,
  diffutils,
  util-linux,
}:
writeShellApplication {
  name = "project-fmt";
  runtimeInputs = [
    coreutils
    diffutils # cmp
    util-linux # flock
  ];
  text = builtins.readFile ./project-fmt.sh;
  meta.description = "Format one file with the formatter its own flake declares";
}
