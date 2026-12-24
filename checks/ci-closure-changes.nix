# checks/ci-closure-changes.nix
#
# What counts as a change to a host when flake.lock moves
# (.github/workflows/closure-changes.py, ADR 0015). Runs on made-up closures:
# directories named like store paths, with every hash different on each side,
# except in shared/, which holds the paths both closures have.
{ pkgs }:
pkgs.runCommand "check-ci-closure-changes" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  rev=1111111111111111111111111111111111111111
  A=$(printf 'a%.0s' {1..32}) B=$(printf 'b%.0s' {1..32})
  C=$(printf 'c%.0s' {1..32}) D=$(printf 'd%.0s' {1..32})

  # put <side> <store path name> <file> <content>; HASH becomes the side's own.
  put() {
    [ "$1" = before ] && h=$A || h=$B
    mkdir -p "$(dirname "$1/$h-$2/$3")"
    printf '%s\n' "''${4//HASH/$h}" >"$1/$h-$2/$3"
  }
  both() { put before "$@"; put after "$@"; }
  run() {
    for side in before after; do ls -d "$PWD/$side"/* "$PWD/shared"/* >"$side.paths"; done
    python3 ${../.github/workflows/closure-changes.py} before.paths after.paths $rev
  }
  # A nixpkgs update that changes nothing: all of this differs, none counts.
  reset() {
    rm -rf before after shared
    mkdir -p "shared/$C-lib"
    both etc hosts "/nix/store/HASH-unit/x"
    put before nixos-system-h-27.05.20261201.aaaaaaa version "27.05.20261201.aaaaaaa $rev"
    put after nixos-system-h-27.05.20261202.bbbbbbb version "27.05.20261202.bbbbbbb $rev-dirty"
    put before nixos-version json "aaaaaaa$(printf '0%.0s' {1..33})"
    put after nixos-version json "bbbbbbb$(printf '1%.0s' {1..33})"
    both source .github/workflows/closure-changes.py ""
    put before source flake.lock old
    put after source flake.lock new
    put after source packages/app/default.nix "a refreshed hash"
    both nixpkgs pkgs/top-level/all-packages.nix "{ }"
    put after nixpkgs new-package.nix "{ }"
    put before app share/man/man1/app.1 old
    put after app share/man/man1/app.1 new
    put before fonts "lib/fontconfig/cache/$A-x86_64.cache-9" old
    put after fonts "lib/fontconfig/cache/$B-x86_64.cache-9" new
  }
  expect() {
    got="$(run)" || { echo "FAIL: $2: exited non-zero" >&2; exit 1; }
    [ "$got" = "$1" ] || { echo "FAIL: $2: said '$got', expected '$1'" >&2; exit 1; }
    echo "ok: $2"
    reset
  }

  reset
  expect "" "only noise"
  put after etc hosts "changed /nix/store/HASH-unit/x"
  expect "etc: changed (hosts)" "a config file's content"
  put after app bin/app "new"
  expect "app: changed (bin/app)" "a program beside changed documentation"
  chmod +x "after/$B-etc/hosts"
  expect "etc: changed (hosts)" "a file made executable"
  ln -sf /nix/store/$B-other/x "after/$B-etc/hosts"
  expect "etc: changed (hosts)" "a file replaced by a link"
  mkdir "after/$B-app/plugins"
  expect "app: changed (plugins)" "an empty directory"
  put after unit-new.service unit "[Unit]"
  expect "unit-new.service: added" "a new unit"
  put before unit-old.service unit "[Unit]"
  expect "unit-old.service: removed" "a removed unit"

  # Two paths of one name: the matching pair is set aside, whatever the order.
  both conf x same
  mkdir "before/$B-conf" "after/$A-conf"
  echo old >"before/$B-conf/x"; echo new >"after/$A-conf/x"
  expect "conf: changed (x)" "one of two paths with the same name"

  # The same two paths on both sides: only which one the unit refers to moves.
  mkdir "shared/$C-app.conf" "shared/$D-app.conf"
  echo strict >"shared/$C-app.conf/x"; echo loose >"shared/$D-app.conf/x"
  put before app.service unit "/nix/store/$C-app.conf/x"
  put after app.service unit "/nix/store/$D-app.conf/x"
  expect "app.service: changed (unit)" "a reference moved to another path of the same name"

  # A comparison that cannot be made must not read as "nothing changed".
  run >/dev/null
  echo "$PWD/after/$A-missing" >>after.paths
  ! python3 ${../.github/workflows/closure-changes.py} before.paths after.paths $rev \
    || { echo "FAIL: a missing path was ignored" >&2; exit 1; }
  : >after.paths
  ! python3 ${../.github/workflows/closure-changes.py} before.paths after.paths $rev \
    || { echo "FAIL: an empty closure was accepted" >&2; exit 1; }

  touch $out
''
