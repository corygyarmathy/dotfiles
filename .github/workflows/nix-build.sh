#!/usr/bin/env bash
# `nix build "$@"`, run a second time when the first attempt failed on a
# download (#232). Every `nix build` in the workflows goes through here.
#
# It lives beside the workflows because it is one, as far as trust goes: it
# runs outside any sandbox in jobs that hold the Cachix token, before a pull
# request is reviewed. Here the AFK agent's path denylist covers it.
#
# Stdout carries only what `nix build` prints there, because callers capture
# it. The exit status is that of the last attempt.
#
# NOT `--fallback`, which Nix's own error message suggests: after one failed
# download it disables that whole cache for 60 seconds, so every unrelated
# path wanted in that window is built from source. A second run keeps what the
# first one downloaded and fetches only the rest.
#
# Only errors Nix itself reports count. With --print-build-logs a builder's
# output is prefixed "<name>> ", and without it the tail quoted after a
# failure is prefixed "> ", so anchoring to the start of the line keeps a test
# that merely prints one of these from being retried.
#
# A failed download does not mean the download failed the build: Nix prints the
# same error when the next cache then serves the path. So a run in which a
# builder also failed or timed out is not retried, or a flaky test would be.
set -uo pipefail

retry_delay="${NIX_BUILD_RETRY_DELAY:-30}"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Stdout is held back until an attempt is final, so a failed first attempt
# cannot leave a path in front of the second one's.
attempt() {
	nix build "$@" 2>&1 >"$work/stdout" | tee "$work/stderr" >&2
	return "${PIPESTATUS[0]}"
}

attempt "$@"
status=$?

if [ "$status" -ne 0 ]; then
	# Colours are stripped only for matching; the job log keeps them.
	sed 's/\x1b\[[0-9;]*m//g' "$work/stderr" >"$work/plain"
	matched=""
	if ! grep -qE "^ *(Reason: builder |error: (builder for |timed out after ))" "$work/plain"; then
		matched="$(grep -m1 -E "^ *error: (unable to download '[^']*': HTTP error [0-9]+|Failed to open archive \()" "$work/plain")"
	fi
	if [ -n "$matched" ]; then
		matched="${matched#"${matched%%[! ]*}"}"
		# To stderr, which the runner also reads for workflow commands. `%` is
		# the escape character there, and URLs contain it.
		echo "::warning title=Retrying nix build after a failed download::${matched//%/%25}" >&2
		sleep "$retry_delay"
		attempt "$@"
		status=$?
	fi
fi

cat "$work/stdout"
exit "$status"
