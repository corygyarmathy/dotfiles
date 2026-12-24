# checks/automerge-nudge.nix
#
# The merge queue (.github/workflows/automerge-nudge.sh): which pull request a
# run rebases, given what GitHub reports about the open ones.
#
# The stand-in `gh` applies the script's own --jq filters to a fixture, so the
# selection is tested and not only the loop over it. It refuses to work without
# GH_REPO, as the real one does outside a checkout.
{ pkgs }:
pkgs.runCommand "check-automerge-nudge" { nativeBuildInputs = [ pkgs.jq ]; } ''
  fail() { echo "FAIL: $*" >&2; cat out >&2; exit 1; }

  mkdir bin
  cat >bin/gh <<'EOF'
  #!${pkgs.runtimeShell}
  [ -n "$GH_REPO" ] || { echo "not a git repository" >&2; exit 1; }
  args=("$@")
  while [ $# -gt 0 ]; do
    [ "$1" = --jq ] && filter="$2"
    shift
  done
  set -- "''${args[@]}"
  case "$1 $2" in
    "pr list") jq -r "$filter" "$STATE/prs.json" ;;
    "pr view") jq -r --argjson n "$3" "first(.[] | select(.number == \$n)) | {mergeable: .now} | $filter" "$STATE/prs.json" ;;
    "pr update-branch")
      [ "$3" = --rebase ] || exit 1
      echo "$4" >>"$STATE/tried"
      jq -e --argjson n "$4" 'any(.[]; .number == $n and .rebases)' "$STATE/prs.json" >/dev/null ;;
    "api repos/o/r/compare/master...sha"*)
      jq -r --arg h "''${2##*...}" "first(.[] | select(.headRefOid == \$h)) | {behind_by: .behind} | $filter" "$STATE/prs.json" ;;
    *) echo "unexpected: gh $*" >&2; exit 99 ;;
  esac
  EOF
  chmod +x bin/gh
  export PATH="$PWD/bin:$PATH" STATE="$PWD" GH_REPO=o/r

  # pr <number> <overrides>: armed, behind, green and rebasable by default.
  # A higher number is armed later unless `armed` says otherwise.
  pr() {
    jq -nc --argjson n "$1" "
      { number: \$n, armed: \$n, branch: \"feat/x\", fork: false, behind: 1,
        ci: \"SUCCESS\", mergeable: \"MERGEABLE\", rebases: true } + ''${2:-{\}}
      | . + { headRefOid: \"sha\(.number)\", headRefName: .branch, isCrossRepository: .fork,
              now: (.now // .mergeable),
              autoMergeRequest: (if .armed then { enabledAt: \"2026-01-0\(.armed)T00:00:00Z\" } else null end),
              statusCheckRollup: [ { name: \"lint\", conclusion: \"SUCCESS\" },
                                   (if .ci == null then empty else { name: \"nixos ci\", conclusion: .ci } end) ] }"
  }

  # expect <what> <numbers it tried to rebase> <status> <pr>...
  expect() {
    what="$1" tried="$2" status="$3"
    shift 3
    printf '%s\n' "$@" | jq -s . >prs.json
    : >tried
    rc=0
    ${pkgs.runtimeShell} ${../.github/workflows/automerge-nudge.sh} >out 2>&1 || rc=$?
    [ "$(paste -sd' ' tried)" = "$tried" ] || fail "$what: tried '$(paste -sd' ' tried)', expected '$tried'"
    [ "$rc" = "$status" ] || fail "$what: exited $rc, expected $status"
    echo "ok: $what"
  }

  expect "an empty queue" "" 0
  expect "one stale pull request" "1" 0 "$(pr 1)"
  expect "only the oldest armed" "2" 0 "$(pr 1 '{armed: 3}')" "$(pr 2)"
  expect "not armed" "" 0 "$(pr 1 '{armed: null}')"
  expect "a fork" "" 0 "$(pr 1 '{fork: true}')"
  expect "Dependabot" "" 0 "$(pr 1 '{branch: "dependabot/x"}')"

  expect "the front is still in CI" "" 0 "$(pr 1 '{behind: 0, ci: null}')" "$(pr 2)"
  expect "the front is about to merge" "" 0 "$(pr 1 '{behind: 0}')" "$(pr 2)"
  expect "stale and still in CI" "1" 0 "$(pr 1 '{ci: ""}')"

  expect "a failure leaves the queue" "2" 0 "$(pr 1 '{behind: 0, ci: "FAILURE"}')" "$(pr 2)"
  expect "a stale failure too" "2" 0 "$(pr 1 '{ci: "FAILURE"}')" "$(pr 2)"
  expect "a conflict is passed over" "2" 0 "$(pr 1 '{mergeable: "CONFLICTING"}')" "$(pr 2)"
  expect "mergeability not computed yet" "1" 0 "$(pr 1 '{mergeable: "UNKNOWN"}')"
  expect "a conflict found by trying" "1 2" 0 \
    "$(pr 1 '{mergeable: "UNKNOWN", now: "CONFLICTING", rebases: false}')" "$(pr 2)"
  expect "a conflict alone is not an error" "1" 0 \
    "$(pr 1 '{mergeable: "UNKNOWN", now: "CONFLICTING", rebases: false}')"
  expect "a rebase that fails for another reason is" "1" 1 "$(pr 1 '{rebases: false}')"

  DRY_RUN=true expect "a dry run" "" 0 "$(pr 1)"

  touch $out
''
