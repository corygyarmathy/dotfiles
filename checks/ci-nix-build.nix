# checks/ci-nix-build.nix
#
# The workflows' `nix build` wrapper (.github/workflows/nix-build.sh): which
# failures earn a second attempt, and what a caller sees afterwards.
#
# Not a VM, and not a real Nix either: the failures it exists for are network
# faults the sandbox cannot produce. A stand-in `nix` replays error text taken
# from the failed runs listed in #232, one outcome per attempt.
{ pkgs }:
pkgs.runCommand "check-ci-nix-build" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }

  mkdir bin
  cat >bin/nix <<'EOF'
  #!${pkgs.runtimeShell}
  n=$(($(cat "$STATE/attempts") + 1))
  echo "$n" >"$STATE/attempts"
  printf '%s\n' "$@" >"$STATE/args.$n"
  case "$(echo "$OUTCOMES" | cut -d' ' -f"$n")" in
    ok) echo "/nix/store/good" ; exit 0 ;;
    nar-416)
      echo "/nix/store/partial"
      echo "error: unable to download 'https://cache.nixos.org/nar/a%2Fb.nar.zst': HTTP error 416" >&2
      exit 1 ;;
    nar-500-coloured)
      printf '\033[31;1merror:\033[0m unable to download '"'"'https://x.cachix.org/nar/\033[35;1ma\033[0m.nar.zst'"'"': HTTP error 500\n' >&2
      exit 1 ;;
    # No HTTP status: the connection itself failed, past Nix's own retries.
    nar-dropped)
      echo "warning: unable to download 'https://x.cachix.org/nar/a.nar.zst': Server returned nothing (no headers, no data) (52) Empty reply from server; retrying in 181 ms (attempt 4/5)" >&2
      echo "error: unable to download 'https://x.cachix.org/nar/a.nar.zst': Server returned nothing (no headers, no data) (52) Empty reply from server" >&2
      exit 1 ;;
    archive)
      printf 'error:\n       … while evaluating\n\n       error: Failed to open archive (Unrecognized archive format)\n' >&2
      exit 1 ;;
    builder)
      echo "error: Cannot build '/nix/store/x.drv'." >&2
      exit 100 ;;
    # A build that prints the error, streamed and then quoted.
    builder-prints-it)
      echo "vm-test> error: unable to download 'https://e.org/x': HTTP error 416" >&2
      echo "       > error: Failed to open archive (nope)" >&2
      exit 1 ;;
    # A download Nix's own retries recovered, then a real failure.
    recovered-then-builder)
      echo "warning: unable to download 'https://e.org/x': HTTP error 200 (curl error: reset); retrying" >&2
      echo "error: Cannot build '/nix/store/x.drv'." >&2
      exit 1 ;;
    # One cache fails, the next serves the path, then the build itself fails.
    # Nix prints the first as an error even though it recovered.
    next-cache-then-builder)
      echo "error: unable to download 'https://x.cachix.org/nar/a.nar.zst': HTTP error 500" >&2
      printf 'error: Cannot build '"'"'/nix/store/x.drv'"'"'.\n       Reason: \033[31;1mbuilder failed with exit code 1\033[0m.\n' >&2
      exit 1 ;;
    next-cache-then-timeout)
      echo "error: unable to download 'https://x.cachix.org/nar/a.nar.zst': HTTP error 500" >&2
      echo "error: timed out after 2 seconds" >&2
      exit 1 ;;
    # The download is what failed the build: its dependents say so.
    nar-500-dependency)
      echo "error: unable to download 'https://x.cachix.org/nar/a.nar.zst': HTTP error 500" >&2
      printf 'error: Cannot build '"'"'/nix/store/x.drv'"'"'.\n       Reason: 1 dependency failed.\n' >&2
      exit 1 ;;
    *) echo "unexpected attempt $n" >&2 ; exit 99 ;;
  esac
  EOF
  chmod +x bin/nix
  export PATH="$PWD/bin:$PATH" STATE="$PWD" NIX_BUILD_RETRY_DELAY=0

  # expect <outcome per attempt> <attempts> <status> <stdout>
  expect() {
    export OUTCOMES="$1"
    echo 0 >attempts
    rc=0
    ${pkgs.runtimeShell} ${../.github/workflows/nix-build.sh} --no-link ".#a b" >stdout 2>stderr || rc=$?
    cat stderr
    [ "$(cat attempts)" = "$2" ] || fail "$1: $(cat attempts) attempts, expected $2"
    [ "$rc" = "$3" ] || fail "$1: exited $rc, expected $3"
    [ "$(cat stdout)" = "$4" ] || fail "$1: stdout was '$(cat stdout)', expected '$4'"
    warnings=$(grep -c '^::warning ' stderr || true)
    [ "$warnings" = "$(($2 - 1))" ] || fail "$1: $warnings warnings for $2 attempts"
    for i in $(seq "$2"); do
      [ "$(cat "args.$i")" = "$(printf 'build\n--no-link\n.#a b')" ] \
        || fail "$1: attempt $i did not receive the arguments unchanged"
    done
  }

  good=/nix/store/good
  expect "ok" 1 0 "$good"

  expect "nar-416 ok" 2 0 "$good"
  grep -qF "::error: unable to download 'https://cache.nixos.org/nar/a%252Fb.nar.zst': HTTP error 416" stderr \
    || fail "the warning does not name the error"
  expect "nar-500-coloured ok" 2 0 "$good"
  expect "nar-500-dependency ok" 2 0 "$good"
  expect "nar-dropped ok" 2 0 "$good"
  expect "archive ok" 2 0 "$good"
  grep -qF "::error: Failed to open archive" stderr || fail "the warning does not name the error"

  # At most twice, and the last attempt's status rather than the first's.
  expect "nar-416 nar-416 ok" 2 1 "/nix/store/partial"
  expect "nar-416 builder" 2 100 ""

  expect "builder" 1 100 ""
  expect "builder-prints-it" 1 1 ""
  expect "recovered-then-builder" 1 1 ""
  expect "next-cache-then-builder" 1 1 ""
  expect "next-cache-then-timeout" 1 1 ""

  # Nothing bypasses the wrapper, and nothing asks for --fallback. A `nix
  # build` in backticks is prose, in a pull request body.
  if grep -nE '^([^#`]*nix build|[^#]*--fallback)' ${../.github/workflows}/*.yml; then
    fail "the workflow lines above call nix build directly or pass --fallback"
  fi

  touch $out
''
