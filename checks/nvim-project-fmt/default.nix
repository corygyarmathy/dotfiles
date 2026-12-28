# Runs the editor's format-on-save in a real Neovim with the real conform.nvim:
# lua/project_fmt.lua (cases.lua), then the Prettier used where a project has no
# formatter of its own (prettier.lua). LazyVim and project-fmt are stubs: the
# first is only a registry called before a save, and the second is slow on
# purpose, so that a test can act while a format is running.
#
# Then the other linters and formatters that could run a repository's code
# (tools.lua), with the real nvim-lint and LazyVim's own settings for them.
{
  runCommandCC,
  writeShellScriptBin,
  neovim-unwrapped,
  prettier,
  go,
  golangci-lint,
  markdownlint-cli2,
  sqlfluff,
  vimPlugins,
}:
let
  stubProjectFmt = writeShellScriptBin "project-fmt" ''
    sleep 0.5
    if [ "$1" = --stdin ]; then sed 's/ *= */ = /'; else sed -i 's/ *= */ = /' "$1"; fi
  '';
in
runCommandCC "check-nvim-project-fmt"
  {
    nativeBuildInputs = [
      neovim-unwrapped
      prettier
      go
      golangci-lint
      markdownlint-cli2
      sqlfluff
      stubProjectFmt
    ];
  }
  ''
    export HOME="$PWD/home"
    mkdir -p "$HOME/.local/state/nvim" config/lua/plugins
    cp ${../../configs/nvim/lua}/*.lua config/lua/
    cp ${../../configs/nvim/lua/plugins/conform.nvim.lua} config/lua/plugins/conform_spec.lua
    cp ${../../configs/nvim/lua/plugins/nvim-lint.lua} config/lua/plugins/lint_spec.lua
    mkdir -p "$HOME/.config/nvim"
    cp ${../../.markdownlint-cli2.yaml} "$HOME/.config/nvim/.markdownlint-cli2.yaml"
    export CONFIG="$PWD/config" CONFORM=${vimPlugins.conform-nvim}
    export LINT=${vimPlugins.nvim-lint} LAZYVIM=${vimPlugins.LazyVim}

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

    run_cases() {
      local name="$1" file="$2" case dir
      for case in $(sed -n 's/^function cases\.\([a-z0-9_]*\)().*/\1/p' "$file"); do
        dir="$PWD/$name/$case"
        mkdir -p "$dir"
        (cd "$dir" && CASE="$case" XDG_STATE_HOME="$dir.state" timeout 300 \
          nvim --headless -u NONE -i NONE -c "luafile $file") > "$dir.log" 2>&1 || true
        if [ "$(cat "$dir/result" 2> /dev/null)" = ok ]; then
          echo "ok: $name $case"
        else
          echo "FAIL: $name $case" >&2
          cat "$dir/result" "$dir.log" >&2 || true
          failed=1
        fi
      done
    }
    run_cases prettier ${./prettier.lua}
    run_cases tools ${./tools.lua}
    [ "$failed" = 0 ]
    touch "$out"
  ''
