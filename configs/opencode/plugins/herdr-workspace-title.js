// Keep a single-agent Herdr workspace named after its OpenCode session title.
//
// OpenCode's title generator publishes session.renamed once the generated title
// is committed, which is earlier than the terminal-title update Herdr sees;
// use that event to rename immediately instead of waiting for a focus change.
//
// The OpenCode server may be shared by several panes, so its process env is not
// tied to one pane. Look the session up in Herdr's agent list by session id.
import { execFile } from "node:child_process";

function herdr(args) {
  const command = process.env.HERDR_BIN_PATH || "herdr";
  return new Promise((resolve) => {
    execFile(command, args, { env: process.env, timeout: 2_000 }, (error, stdout) => {
      if (error) return resolve(undefined);
      try {
        resolve(JSON.parse(stdout));
      } catch {
        resolve(undefined);
      }
    });
  });
}

export default {
  id: "cg.herdr-workspace-title",
  async setup(ctx) {
    if (process.env.HERDR_ENV !== "1" || !process.env.HERDR_SOCKET_PATH) return;

    const controller = new AbortController();
    void (async () => {
      try {
        const events = ctx.event.subscribe({
          types: ["session.renamed"],
          signal: controller.signal,
        });
        for await (const event of events) {
          const sessionID = event?.data?.sessionID;
          const title = typeof event?.data?.title === "string" ? event.data.title.trim() : "";
          if (typeof sessionID !== "string" || !title) continue;

          const listed = await herdr(["agent", "list"]);
          const agents = listed?.result?.agents;
          if (!Array.isArray(agents)) continue;

          const agent = agents.find((entry) => entry.agent_session?.value === sessionID);
          const workspaceID = agent?.workspace_id;
          if (typeof workspaceID !== "string") continue;
          if (agents.filter((entry) => entry.workspace_id === workspaceID).length !== 1) continue;

          const workspaces = await herdr(["workspace", "list"]);
          const workspace = workspaces?.result?.workspaces?.find((entry) => entry.workspace_id === workspaceID);
          if (!workspace || workspace.label === title) continue;

          await herdr(["workspace", "rename", workspaceID, title]);
        }
      } catch (error) {
        if (!controller.signal.aborted) {
          console.error("herdr-workspace-title: lost event stream", error);
        }
      }
    })();

    return () => controller.abort();
  },
};
