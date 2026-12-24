# checks/ci-already-tested.nix
#
# When a push to master may skip the checks its pull request already ran
# (.github/workflows/already-tested.sh). The stand-in `gh` applies the script's
# own --jq filters to a fixture; a missing file is a failed request.
{ pkgs }:
pkgs.runCommand "check-ci-already-tested" { nativeBuildInputs = [ pkgs.jq ]; } ''
  mkdir bin
  cat >bin/gh <<'EOF'
  #!${pkgs.runtimeShell}
  case "$2" in
    repos/o/r/commits/landed/pulls) f=pulls ;;
    repos/o/r/git/commits/landed) f=landed ;;
    repos/o/r/git/commits/head) f=head ;;
    "repos/o/r/commits/head/check-runs?check_name=nixos%20ci") f=runs ;;
    *) echo "unexpected: gh $*" >&2; exit 99 ;;
  esac
  [ "$3" = --jq ] && jq -r "$4" "$STATE/$f"
  EOF
  chmod +x bin/gh
  export PATH="$PWD/bin:$PATH" STATE="$PWD/state" GH_REPO=o/r

  run() { echo "{\"app\":{\"slug\":\"$1\"},\"conclusion\":$2}"; }
  # A pull request that passed and landed unchanged.
  reset() {
    rm -rf state; mkdir state
    echo '[{"merge_commit_sha":"landed","head":{"sha":"head"}}]' >state/pulls
    echo '{"tree":{"sha":"t1"}}' | tee state/landed >state/head
    runs "$(run github-actions '"success"')"
  }
  runs() { printf '%s\n' "$@" | jq -s '{check_runs: .}' >state/runs; }
  expect() {
    got="$(${pkgs.runtimeShell} ${../.github/workflows/already-tested.sh} landed)" \
      || { echo "FAIL: $2: exited non-zero" >&2; exit 1; }
    [ "$got" = "$1" ] || { echo "FAIL: $2: said '$got', expected $1" >&2; exit 1; }
    echo "ok: $2"
    reset
  }

  reset
  expect true "landed as tested"
  echo '{"tree":{"sha":"t2"}}' >state/head; expect false "the files differ"
  echo '[]' >state/pulls; expect false "pushed without a pull request"
  echo '[{"merge_commit_sha":"other","head":{"sha":"head"}}]' >state/pulls
  expect false "a pull request that landed as another commit"
  runs; expect false "the gate never ran"
  runs "$(run github-actions '"failure"')"; expect false "the gate failed"
  runs "$(run github-actions null)"; expect false "the gate is still running"
  runs "$(run github-actions '"success"')" "$(run github-actions '"failure"')"
  expect false "one of two gate runs failed"
  runs "$(run some-app '"success"')"; expect false "another app reported the gate"
  for f in pulls landed head runs; do
    rm "state/$f"; expect false "the $f request fails"
  done

  touch $out
''
