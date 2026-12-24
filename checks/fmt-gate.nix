# checks/fmt-gate.nix
#
# Item 4 of #219: test the formatting gate against correctly and incorrectly
# formatted input. Until this existed, the only evidence the gate worked was a
# green run - which looks identical whether the gate would have caught a dirty
# PR or not.
#
# Not a VM: what is under test is the exit behaviour of the formatter wrapper
# and the treefmt.toml it consumes, not a running service. The Nix build
# sandbox has no nix daemon, so `nix fmt`'s resolution hop - evaluating this
# flake and execing the wrapper - is out of reach here; CI's lint job
# exercises it every run (`nix fmt -- --ci` on a real checkout). Everything
# from the wrapper onward is under test, by running the same `self.formatter`
# derivation the `nix fmt` hop would exec, against scratch git repos carrying
# this repo's treefmt.toml.
#
# The clean expectations are not stored in the repo: they are produced by the
# pinned formatters inside the check. Checked-in "correctly formatted" samples
# would drift from flake.lock the same way a PATH binary does - the failure
# mode ADR 0008 exists to close. The dirty samples are instead what every
# assertion pivots on: the gate must reject them, the write pass must change
# them, and the gate must then accept its own output.
{
  pkgs,
  self,
}:
let
  inherit (pkgs) lib;

  # Every extension treefmt.toml declares, without the dot. An include of any
  # other shape is refused, because neither the samples nor opencode's list
  # could be held to it.
  extensions = lib.unique (
    map (
      glob:
      let
        match = builtins.match "\\*\\.([A-Za-z0-9_+-]+)" glob;
      in
      if match == null then
        throw "fmt-gate: treefmt.toml includes \"${glob}\", but only \"*.ext\" can be checked"
      else
        builtins.head match
    ) (lib.concatMap (f: f.includes) (lib.attrValues (lib.importTOML ../treefmt.toml).formatter))
  );

  # One per line. Python because the file has comments and trailing commas,
  # which neither jq nor fromJSON accepts.
  opencodeExtensions =
    pkgs.runCommand "opencode-extensions"
      { nativeBuildInputs = [ (pkgs.python3.withPackages (ps: [ ps.json5 ])) ]; }
      ''
        python3 -c 'import json5, sys; print(*json5.load(sys.stdin)["formatter"]["treefmt"]["extensions"], sep="\n")' \
          < ${../configs/opencode/opencode.jsonc} > "$out"
      '';

  # The same wrapper `nix fmt` execs. x86_64-linux only, matching the checks
  # wiring in flake.nix.
  formatter = self.formatter.x86_64-linux;

  # What the editor and the opencode harness call. It asks nix for the
  # project's formatter, and there is no daemon here to answer, so a stub
  # does - and counts, because not asking again is the point of the script.
  projectFmt = pkgs.callPackage ../packages/project-fmt { };
  stubNix = pkgs.writeShellScriptBin "nix" ''
    echo asked >> "$NIX_STUB_LOG"
    [ -z "''${NIX_STUB_FAIL:-}" ] || exit 1
    echo ${formatter}/bin/formatter
  '';
in
pkgs.runCommand "check-fmt-gate" { nativeBuildInputs = [ pkgs.git ]; } ''
    set -eu

  fail() { echo "FAIL: fmt-gate: $*" >&2; exit 1; }
  assert_rc() { # assert_rc <0|ne0> <label> <cmd...>
    want=$1; label=$2; shift 2
    log="$PWD/last.log"
    set +e
    "$@" >"$log" 2>&1
    rc=$?
    set -e
    if [ "$want" = 0 ] && [ "$rc" -ne 0 ]; then
      echo "--- $label: exited $rc, expected 0" >&2
      cat "$log" >&2
      fail "$label exited $rc, expected 0"
    elif [ "$want" = ne0 ] && [ "$rc" = 0 ]; then
      fail "$label exited 0, expected failure"
    fi
  }

    # treefmt writes its cache outside the tree unless told otherwise; keep
    # everything sandbox-local. `orig` and the caches live outside the scratch
    # repos: anything inside one is walked and formatted.
    export HOME="$PWD/home"
    export XDG_CACHE_HOME="$PWD/cache"
    export XDG_CONFIG_HOME="$PWD/config"
    mkdir -p "$HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"

    ############################################################
    # Scratch repo: this repo's treefmt.toml, dirty samples of
    # every file type the pipeline claims to cover, and a dirty
    # file the excludes claim to cover.
    ############################################################
    repo="$PWD/repo"
    orig="$PWD/orig"
    buildroot="$PWD"
    mkdir "$repo" "$orig"
    cp ${../treefmt.toml} "$repo/treefmt.toml"
    cd "$repo"
    git init -q
    git config user.email check@example.com
    git config user.name fmt-gate

    printf 'x=1\n\ndef  f( a, b ) :\n    return a+b\n' > dirty.py
    printf 'package main\n\nfunc main(){\nx:=1\n_ = x\n}\n' > dirty.go
    printf '{\n  a = 1;b = 2;\n}\n' > dirty.nix
    printf '#  Heading\n\n\nsome  text\n\n- a\n  - b\n' > dirty.md
    printf '#!/bin/sh\nif true; then\n  echo hi\nfi\n' > dirty.sh
    printf 'a{color:red;top:0}\n' > dirty.css
    printf '<div><p>hi</p>\n<ul><li>a</li></ul></div>\n' > dirty.html
    printf '{"a":1,\n"b":[1,2]}\n' > dirty.json
    printf '{"a":1, // c\n"b":[1,2]}\n' > dirty.jsonc
    printf 'local x=1\nif x==1 then print( x ) end\n' > dirty.lua
    printf 'a=1\n[b]\nc   =  2\n' > dirty.toml
    printf 'a:   1\nb:\n    - x\n' > dirty.yaml
    printf 'a:   1\nb:\n    - x\n' > dirty.yml
    # secrets/*.yaml is excluded globally (sops payloads): the gate must ignore it.
    mkdir secrets
    printf '\tkey:  "value"\n\tlist:\n-\ta\n-\tb\n' > secrets/dirty.yaml

    # From treefmt.toml, so a formatter cannot be added without a sample.
    samples="${lib.concatMapStringsSep " " (ext: "dirty.${ext}") extensions}"
    for f in $samples; do
      [ -e "$f" ] || fail "treefmt.toml formats *.''${f##*.}, but there is no $f sample here"
    done

    # opencode only calls project-fmt for the extensions it lists.
    for ext in ${toString extensions}; do
      grep -qxF ".$ext" ${opencodeExtensions} \
        || fail "treefmt.toml formats *.$ext, but configs/opencode/opencode.jsonc does not list .$ext"
    done

    for f in $samples secrets/dirty.yaml; do
      mkdir -p "$orig/$(dirname "$f")"
      cp "$f" "$orig/$f"
    done
    git add -A

    # A tree that is dirty under the pipeline must fail the gate - the whole
    # point of `--ci`. (--ci formats in place and then fails on the change,
    # which the next two assertions lean on.)
    assert_rc ne0 "gate on dirty tree" ${formatter}/bin/formatter --ci

    # Every dirty sample was changed, and the excluded file was not.
    for f in $samples; do
      cmp -s "$f" "$orig/$f" && fail "$f was not reformatted under --ci"
    done
    cmp -s secrets/dirty.yaml "$orig/secrets/dirty.yaml" \
      || fail "secrets/*.yaml was reformatted despite the exclude"

    # Write mode on the now-clean tree is a no-op that exits 0, and the gate
    # accepts its own output.
    assert_rc 0 "write mode on clean tree" ${formatter}/bin/formatter
    assert_rc 0 "gate on formatted tree" ${formatter}/bin/formatter --ci

    # Each file type re-dirtied on its own must fail the gate on its own: the
    # per-formatter half of item 4. (The tree was proven clean one assertion
    # ago, so each failure is attributable to the file just re-dirtied.)
    for f in $samples; do
      cp "$orig/$f" "$f"
      assert_rc ne0 "gate on re-dirtied $f" ${formatter}/bin/formatter --ci
      ${formatter}/bin/formatter >/dev/null 2>&1 # clean up for the next iteration
    done

    ############################################################
    # project-fmt must agree with the gate, in place and over
    # stdin. dirty.md is the sample that matters most: it only
    # comes out right when both Markdown formatters find this
    # repo's config from treefmt's temporary file.
    ############################################################
    cp ${../.prettierrc.yaml} .prettierrc.yaml
    cp ${../.markdownlint-cli2.yaml} .markdownlint-cli2.yaml
    touch flake.nix
    git add -A
    export NIX_STUB_LOG="$buildroot/nix-stub.log"
    export PATH="${stubNix}/bin:$PATH"
    for f in $samples secrets/dirty.yaml; do
      cp "$orig/$f" "$f"
      ${formatter}/bin/formatter "$f" >/dev/null 2>&1
      cp "$f" "$buildroot/want"
      cp "$orig/$f" "$f"
      ${projectFmt}/bin/project-fmt --stdin "$f" < "$f" > "$buildroot/got" 2>/dev/null
      cmp "$buildroot/want" "$buildroot/got" || fail "project-fmt --stdin disagrees with the gate on $f"
      cmp -s "$f" "$orig/$f" || fail "project-fmt --stdin wrote to $f"
      ${projectFmt}/bin/project-fmt "$f" >/dev/null 2>&1
      cmp "$buildroot/want" "$f" || fail "project-fmt disagrees with the gate on $f"
    done
    grep -q '^    - b$' dirty.md || fail "project-fmt ignored the repo's Markdown config"
    [ -z "$(git ls-files --others)" ] || fail "project-fmt left files behind: $(git ls-files --others)"
    [ "$(wc -l < "$NIX_STUB_LOG")" = 1 ] || fail "project-fmt rebuilt an unchanged formatter"
    echo '# changed' >> flake.nix
    ${projectFmt}/bin/project-fmt dirty.py >/dev/null 2>&1
    [ "$(wc -l < "$NIX_STUB_LOG")" = 2 ] || fail "project-fmt kept a formatter whose flake changed"

    # A flake that stops evaluating leaves the last formatter in use, and is
    # asked again next time.
    echo '# broken' >> flake.nix
    for want in 3 4; do
      cp "$orig/dirty.py" dirty.py
      NIX_STUB_FAIL=1 ${projectFmt}/bin/project-fmt dirty.py >/dev/null 2>&1 \
        || fail "project-fmt gave up when the flake did not build"
      cmp -s dirty.py "$orig/dirty.py" && fail "project-fmt did not format when the flake did not build"
      [ "$(wc -l < "$NIX_STUB_LOG")" = "$want" ] || fail "project-fmt did not retry a failed build"
    done

    # A lint error nothing can fix must not discard the formatting.
    printf '# T\n\n*  a\n\n### Skipped level\n' > lint.md
    ${projectFmt}/bin/project-fmt --stdin lint.md < lint.md > "$buildroot/got" 2>/dev/null \
      || fail "project-fmt --stdin discarded a partly fixed file"
    grep -q '^- a$' "$buildroot/got" || fail "project-fmt --stdin did not format around a lint error"
    # Nothing formatted at all is still a failure.
    printf 'def (:\n' > broken.py
    assert_rc ne0 "project-fmt --stdin on a syntax error" \
      sh -c '${projectFmt}/bin/project-fmt --stdin broken.py < broken.py'

    # Prettier formats package.json by its name, which --stdin cannot give it.
    printf '{"files": ["a","b"]}\n' > package.json
    ${projectFmt}/bin/project-fmt --stdin package.json < package.json > "$buildroot/got" 2>/dev/null
    cmp package.json "$buildroot/got" || fail "project-fmt --stdin changed package.json"

    # A nested flake without a treefmt.toml does not hide the project's.
    mkdir nested
    touch nested/flake.nix
    cp "$orig/dirty.nix" nested/dirty.nix
    asked=$(wc -l < "$NIX_STUB_LOG")
    ${projectFmt}/bin/project-fmt nested/dirty.nix >/dev/null 2>&1
    cmp -s nested/dirty.nix "$orig/dirty.nix" && fail "project-fmt did not format beside a nested flake"
    [ "$(wc -l < "$NIX_STUB_LOG")" = "$asked" ] || fail "project-fmt used a nested flake's formatter"

    # A caller that goes away must not leave treefmt's temporary file behind.
    { ${projectFmt}/bin/project-fmt --stdin dirty.py < "$orig/dirty.py" 2>&1 || true; } | true
    sleep 2
    [ -z "$(find . -name 'treefmt-stdin-*')" ] || fail "project-fmt left a temporary file behind"

    ############################################################
    # A formatter declared without its binary must be a hard
    # error, not a silent skip.
    ############################################################
  repo2="$buildroot/repo2"
  mkdir "$repo2"
  cp ${../treefmt.toml} "$repo2/treefmt.toml"
  # cp preserves the store path's read-only mode; the append below needs write.
  chmod u+w "$repo2/treefmt.toml"
    printf '\n[formatter.not-a-real-formatter]\ncommand = "not-a-real-formatter"\nincludes = ["*.txt"]\n' >> "$repo2/treefmt.toml"
    cd "$repo2"
    git init -q
    git add -A
    assert_rc ne0 "declared formatter without a binary" ${formatter}/bin/formatter

    touch "$out"
''
