# Runs configs/nvim/lua/project_fmt.lua in a real Neovim with the real
# conform.nvim. LazyVim and project-fmt are stubs: the first is only a registry
# called before a save, and the second is slow on purpose, so that a test can
# act while a format is running.
{
  runCommand,
  writeShellScriptBin,
  neovim-unwrapped,
  vimPlugins,
}:
let
  stubProjectFmt = writeShellScriptBin "project-fmt" ''
    sleep 0.5
    if [ "$1" = --stdin ]; then sed 's/ *= */ = /'; else sed -i 's/ *= */ = /' "$1"; fi
  '';
in
runCommand "check-nvim-project-fmt"
  {
    nativeBuildInputs = [
      neovim-unwrapped
      stubProjectFmt
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME/.local/state/nvim" config/lua/plugins
    cp ${../../configs/nvim/lua/project_fmt.lua} config/lua/project_fmt.lua
    cp ${../../configs/nvim/lua/plugins/conform.nvim.lua} config/lua/plugins/conform_spec.lua
    export CONFIG="$PWD/config" CONFORM=${vimPlugins.conform-nvim}

    failed=0
    for case in $(sed -n 's/^cases\.\([a-z_]*\) = .*/\1/p' ${./cases.lua}); do
      mkdir -p "$PWD/$case"
      touch "$case/flake.nix" "$case/treefmt.toml"
      printf 'x=1\n' > "$case/a.txt"
      (cd "$case" && CASE="$case" timeout 60 nvim --headless -u NONE -i NONE a.txt -c 'luafile ${./cases.lua}') \
        > "$case.log" 2>&1 || true
      if (cd "$case" && CASE="$case" VERIFY=1 nvim --headless -u NONE -i NONE -c 'luafile ${./cases.lua}') 2>> "$case.log"; then
        echo "ok: $case"
      else
        echo "FAIL: $case" >&2
        cat "$case.log" >&2
        failed=1
      fi
    done
    [ "$failed" = 0 ]
    touch "$out"
  ''
