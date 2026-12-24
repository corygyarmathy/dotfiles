# Herdr plugin that renames a single-agent workspace to the OpenCode session
# title OpenCode already publishes as the pane terminal title.
{
  stdenvNoCC,
  writeShellApplication,
  writeText,
  coreutils,
  jq,
  util-linux,
}:
let
  script = writeShellApplication {
    name = "herdr-opencode-workspace-title";
    runtimeInputs = [
      coreutils
      jq
      util-linux # flock
    ];
    text = builtins.readFile ./workspace-title.sh;
  };

  hook = {
    command = [ "${script}/bin/herdr-opencode-workspace-title" ];
  };

  manifest = writeText "herdr-plugin.toml" ''
    id = "cg.opencode-workspace-title"
    name = "OpenCode workspace title"
    version = "0.1.0"
    min_herdr_version = "0.9.5"
    description = "Keep a single-agent workspace named after its OpenCode session title"
    platforms = ["linux"]

    [[startup]]
    command = ${builtins.toJSON hook.command}

    [[events]]
    on = "pane.agent_detected"
    command = ${builtins.toJSON hook.command}

    [[events]]
    on = "pane.agent_status_changed"
    command = ${builtins.toJSON hook.command}

    [[events]]
    on = "pane.focused"
    command = ${builtins.toJSON hook.command}

    [[events]]
    on = "workspace.focused"
    command = ${builtins.toJSON hook.command}
  '';
in
stdenvNoCC.mkDerivation {
  pname = "herdr-opencode-workspace-title";
  version = "0.1.0";
  dontUnpack = true;
  installPhase = ''
    mkdir -p $out
    cp ${manifest} $out/herdr-plugin.toml
  '';
  meta.description = "Herdr plugin that names single-agent workspaces from OpenCode session titles";
}
