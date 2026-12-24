#!/usr/bin/env bash
# One step of the merge queue: rebase the pull request whose turn it is.
# automerge-nudge.yml says when this runs and why it exists.
#
# The queue is every open pull request armed for auto-merge, oldest armed
# first. Only the front one is rebased, because the merge of one makes every
# other stale again.
#
# It lives beside the workflows so that the AFK agent's path denylist covers
# it: it runs with a token that can push to any branch here.
set -euo pipefail

: "${GH_REPO:?}" # gh reads it too: there is no --repo below

# Dependabot is left out because it stops maintaining a branch that anyone else
# has pushed to, and a fork's branch is not this token's to push.
queue="$(gh pr list --base master --state open --limit 100 \
	--json number,headRefOid,headRefName,isCrossRepository,mergeable,autoMergeRequest,statusCheckRollup \
	--jq '[.[] | select(
          .autoMergeRequest != null
          and (.isCrossRepository | not)
          and (.headRefName | startswith("dependabot/") | not)
        )]
        | sort_by(.autoMergeRequest.enabledAt, .number)
        | .[]
        | [ .number, .headRefOid, .mergeable,
            # Null conclusions and an absent gate both mean CI has not finished.
            ([.statusCheckRollup[] | select(.name == "nixos ci") | .conclusion // ""]
              | if any(. != "" and . != "SUCCESS") then "red" else "ok" end)
          ]
        | @tsv')"

if [ -z "$queue" ]; then
	echo "::notice::the merge queue is empty"
	exit 0
fi

failed=0
while IFS=$'\t' read -r pr head mergeable ci; do
	if [ "$mergeable" = CONFLICTING ]; then
		echo "::warning::skipping #$pr: it conflicts with master"
		continue
	fi
	if [ "$ci" = red ]; then
		echo "::warning::skipping #$pr: nixos ci failed on it"
		continue
	fi

	# Not `mergeStateStatus == BEHIND`: GitHub computes that lazily, so it is
	# UNKNOWN just after a push to master, which is when this runs.
	behind="$(gh api "repos/$GH_REPO/compare/master...$head" --jq .behind_by)"
	if [ "$behind" -eq 0 ]; then
		echo "::notice::#$pr is up to date and at the front: it merges when nixos ci passes"
		exit 0
	fi

	if [ "${DRY_RUN:-false}" = true ]; then
		echo "::notice::dry run: would rebase #$pr, $behind commits behind master"
		exit 0
	fi
	if gh pr update-branch --rebase "$pr"; then
		echo "::notice::rebased #$pr onto master"
		exit 0
	fi

	# `mergeable` is computed lazily as well, so a conflict can first show here.
	if [ "$(gh pr view "$pr" --json mergeable --jq .mergeable)" = CONFLICTING ]; then
		echo "::warning::skipping #$pr: it conflicts with master"
	else
		echo "::error::could not rebase #$pr"
		failed=1
	fi
done <<<"$queue"

exit "$failed"
