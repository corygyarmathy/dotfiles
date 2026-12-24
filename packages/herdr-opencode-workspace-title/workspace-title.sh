# Follow an OpenCode session's generated title into its workspace label.
#
# OpenCode puts "OC | <session title>" in the terminal title and Herdr already
# tracks that as terminal_title_stripped. Herdr's plugin hooks do not include
# pane.updated (terminal-title changes are high volume), so reconcile when an
# agent is detected, changes state, gains focus, or when the server starts.
#
# Only single-agent workspaces are renamed: with two agents in one workspace
# there is no one title that describes the workspace, and the sidebar still
# shows each agent's terminal title. The agent sidebar / direct title display
# is the automatic identity; the workspace rename just makes the Space row
# match it when there is no ambiguity.
set -euo pipefail

herdr_bin="${HERDR_BIN_PATH:-herdr}"
state_dir="${HERDR_PLUGIN_STATE_DIR:-/tmp}"
mkdir -p "$state_dir"

# Several hooks can fire for one state transition; serialise the read/rename.
exec 9>"$state_dir/workspace-title.lock"
flock -w 2 9 || exit 0

agents_json="$("$herdr_bin" agent list 2>/dev/null)" || exit 0
workspaces_json="$("$herdr_bin" workspace list 2>/dev/null)" || exit 0

jq -rn --argjson agents "$agents_json" --argjson workspaces "$workspaces_json" '
  ($workspaces.result.workspaces // [])[] as $ws |
  ([ $agents.result.agents[] | select(.workspace_id == $ws.workspace_id) ]) as $agents |
  if ($agents | length) == 1 and $agents[0].agent == "opencode" then
    ($agents[0].terminal_title_stripped // "") as $raw |
    ($agents[0].cwd // "" | split("/") | last) as $base |
    # The OpenCode plugin sets the full session title immediately. Only act as
    # a fallback while the workspace still has its default directory-name
    # label, so terminal-title truncation cannot overwrite that full title.
    if $ws.label == $base and ($raw | test("^OC *\\|")) then
      ($raw
        | sub("^OC *\\| *"; "")
        | gsub("[\\t\\r\\n]+"; " ")
        | gsub("^ +| +$"; "")) as $title |
      if ($title | length) > 0 and $title != $ws.label then
        [$ws.workspace_id, $title] | @tsv
      else
        empty
      end
    else
      empty
    end
  else
    empty
  end
' | while IFS=$'\t' read -r workspace_id title; do
	"$herdr_bin" workspace rename "$workspace_id" "$title" >/dev/null 2>&1 || true
done
