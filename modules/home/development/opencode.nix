# OpenCode AI coding agent
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.cg.home.opencode;

  # Herdr ships the OpenCode integration assets alongside its binary. Stage them
  # in one store directory so the V2 TUI entrypoint's relative
  # `../herdr-tui-session.js` import still resolves after home-manager symlinks
  # each file individually.
  herdrOpencodeIntegration = pkgs.runCommand "herdr-opencode-integration" { } ''
    mkdir -p $out/plugins $out/herdr-opencode
    cp ${pkgs.herdr}/share/herdr/integrations/opencode/herdr-agent-state.js $out/plugins/herdr-agent-state.js
    cp ${pkgs.herdr}/share/herdr/integrations/opencode/herdr-tui-session.js $out/herdr-tui-session.js
    cp ${pkgs.herdr}/share/herdr/integrations/opencode/tui.js $out/herdr-opencode/tui.js
  '';

  # Finished sessions make no sound. Questions, permission requests and errors
  # keep theirs. OpenCode can only turn off all sounds at once, so these two play
  # silence, and it needs an absolute path, which cli.json cannot know.
  silence = pkgs.runCommand "silence.wav" { nativeBuildInputs = [ pkgs.sox ]; } ''
    sox --null --rate 44100 --channels 1 --bits 16 $out trim 0 0.1
  '';
  cliConfig = lib.recursiveUpdate (lib.importJSON ../../../configs/opencode/cli.json) {
    attention.sounds = {
      done = "${silence}";
      subagent_done = "${silence}";
    };
  };

  # Inside Herdr, Herdr raises the popups (configs/herdr/config.toml), so
  # OpenCode's own are only for a session outside it. A wrapper rather than a
  # shell alias, because Herdr also starts OpenCode itself.
  opencode = pkgs.symlinkJoin {
    name = "opencode-herdr-aware";
    paths = [ pkgs.opencode ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/opencode --run ${lib.escapeShellArg ''
        if [ "''${HERDR_ENV:-}" = 1 ] && [ -z "''${OPENCODE_CLI_CONFIG_CONTENT:-}" ]; then
          # Herdr already shows the workspace title and agent state, so OpenCode's
          # 42-column session sidebar is duplicate chrome inside it. Hide it by
          # default; its toggle (leader+b) still opens it on demand.
          export OPENCODE_CLI_CONFIG_CONTENT='{"attention":{"notifications":false},"session":{"sidebar":"hide"}}'
        fi
      ''}
    '';
  };
in
{
  options.cg.home.opencode.enable = lib.mkEnableOption "OpenCode AI coding agent";

  config = lib.mkIf cfg.enable {
    # Source portable config files
    # These files can be used standalone on non-NixOS systems
    # force = true replaces the pre-existing unmanaged files opencode writes
    # into ~/.config/opencode on first launch (e.g. a bare $schema stub).
    xdg.configFile."opencode/opencode.jsonc" = {
      source = ../../../configs/opencode/opencode.jsonc;
      force = true;
    };
    xdg.configFile."opencode/tui.jsonc" = {
      source = ../../../configs/opencode/tui.jsonc;
      force = true;
    };
    # OpenCode V2 TUI config. The `plugins` entry registers the herdr V2 TUI
    # integration; keeping it here means `herdr integration install opencode`
    # never has to rewrite a home-manager-managed config file.
    xdg.configFile."opencode/cli.json" = {
      source = (pkgs.formats.json { }).generate "opencode-cli.json" cliConfig;
      force = true;
    };

    # Instructions for every session, whatever the project. Not called AGENTS.md
    # in this repo, or OpenCode would load it again when it reads that directory.
    xdg.configFile."opencode/AGENTS.md".source = ../../../configs/opencode/global-instructions.md;

    # OpenCode loads whatever is in plugins/ by itself.
    xdg.configFile."opencode/plugins/hold-finished-pushes.js".source =
      ../../../configs/opencode/plugins/hold-finished-pushes.js;
    xdg.configFile."opencode/plugins/herdr-workspace-title.js".source =
      ../../../configs/opencode/plugins/herdr-workspace-title.js;

    # Herdr's managed OpenCode integration assets, sourced from the pinned
    # herdr package rather than installed by a local `herdr integration`
    # command, so they stay reproducible and version-locked to herdr.
    xdg.configFile."opencode/plugins/herdr-agent-state.js" = {
      source = "${herdrOpencodeIntegration}/plugins/herdr-agent-state.js";
      force = true;
    };
    xdg.configFile."opencode/herdr-tui-session.js" = {
      source = "${herdrOpencodeIntegration}/herdr-tui-session.js";
      force = true;
    };
    xdg.configFile."opencode/herdr-opencode/tui.js" = {
      source = "${herdrOpencodeIntegration}/herdr-opencode/tui.js";
      force = true;
    };

    # opencode only runs LSP servers that are already installed (all provided
    # by the nvim module's home.packages). Never let it npm/GitHub-download its
    # own copies: the fleet ships pinned nixpkgs binaries, reproducible on
    # every redeploy.
    home.sessionVariables.OPENCODE_DISABLE_LSP_DOWNLOAD = "true";

    home.packages = [
      opencode
      # The formatter command in opencode.jsonc.
      (pkgs.project-fmt or (pkgs.callPackage ../../../packages/project-fmt { }))
    ];
  };
}
