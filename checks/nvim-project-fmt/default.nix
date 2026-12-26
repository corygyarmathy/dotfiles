# Runs the editor's format-on-save in a real Neovim with the real conform.nvim:
# lua/project_fmt.lua (cases.lua), then the Prettier used where a project has no
# formatter of its own (prettier.lua). LazyVim and project-fmt are stubs: the
# first is only a registry called before a save, and the second is slow on
# purpose, so that a test can act while a format is running.
{
  runCommand,
  writeShellScriptBin,
  neovim-unwrapped,
  prettier,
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
      prettier
      stubProjectFmt
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME/.local/state/nvim" config/lua/plugins
    cp ${../../configs/nvim/lua}/*.lua config/lua/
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

    for case in $(sed -n 's/^function cases\.\([a-z0-9_]*\)().*/\1/p' ${./prettier.lua}); do
      dir="$PWD/prettier/$case"
      mkdir -p "$dir"
      (cd "$dir" && CASE="$case" XDG_STATE_HOME="$dir.state" timeout 120 \
        nvim --headless -u NONE -i NONE -c 'luafile ${./prettier.lua}') > "$dir.log" 2>&1 || true
      if [ "$(cat "$dir/result" 2> /dev/null)" = ok ]; then
        echo "ok: prettier $case"
      else
        echo "FAIL: prettier $case" >&2
        cat "$dir/result" "$dir.log" >&2 || true
        failed=1
      fi
    done
    [ "$failed" = 0 ]
    touch "$out"
  ''
