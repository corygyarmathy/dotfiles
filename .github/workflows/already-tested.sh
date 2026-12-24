#!/usr/bin/env bash
# Prints `true` when `nixos ci` already passed on exactly the files in commit
# $1, on the pull request that landed it, and `false` otherwise.
#
# The commits differ even when the files do not, because every merge mints a new
# one. So this compares trees. A pull request behind master was tested as a
# merge with it, which is not its head's tree, and so does not match.
#
# `false` costs a repeated run and a wrong `true` promotes untested files, so
# any doubt, a failed request included, is `false`.
set -uo pipefail

: "${GH_REPO:?}"
sha="$1"

tested() {
	local head tree landed gate
	head="$(gh api "repos/$GH_REPO/commits/$sha/pulls" \
		--jq "[.[] | select(.merge_commit_sha == \"$sha\")] | if length == 1 then .[0].head.sha else empty end")" || return 1
	[ -n "$head" ] || return 1

	landed="$(gh api "repos/$GH_REPO/git/commits/$sha" --jq .tree.sha)" || return 1
	tree="$(gh api "repos/$GH_REPO/git/commits/$head" --jq .tree.sha)" || return 1
	[ -n "$landed" ] && [ "$landed" = "$tree" ] || return 1

	gate="$(gh api "repos/$GH_REPO/commits/$head/check-runs?check_name=nixos%20ci" \
		--jq '[.check_runs[] | select(.app.slug == "github-actions") | .conclusion] | length > 0 and all(. == "success")')" || return 1
	[ "$gate" = true ]
}

if tested; then echo true; else echo false; fi
