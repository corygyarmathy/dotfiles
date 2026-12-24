// Sends "finished" to the phone only when nobody is at the computer.
//
// The phone's level is "attention", so on its own it gets permission requests and
// questions. This raises a finished turn to that level when, five minutes later,
// the screen is locked and the session has not started again. OpenCode itself
// drops one whose session was opened or prompted in the meantime.
//
// A failed turn is raised at once: nothing else will move that session.
//
// A plain object without imports, so the check can run it outside OpenCode.
import { execFile } from "node:child_process";

const HOLD_MS = 5 * 60_000;
// Active only while the screen is locked (modules/home/desktop/quickshell-lock.nix).
const LOCK_UNITS = ["quickshell-lock.service", "hyprlock.service"];

function screenLocked() {
  return new Promise((resolve) => {
    execFile("systemctl", ["--user", "--quiet", "is-active", ...LOCK_UNITS], (error) => {
      // A number is systemctl saying that neither is active. Anything else means
      // it did not run, and then a push too many is better than none ever.
      resolve(typeof error?.code !== "number");
    });
  });
}

export default {
  id: "cg.hold-finished-pushes",
  async setup(ctx) {
    // Session ID to the function that drops its held push.
    const held = new Map();

    // Whether the whole time passed, rather than being dropped on the way.
    function hold(sessionID) {
      held.get(sessionID)?.();
      return new Promise((resolve) => {
        const settle = (passed) => {
          clearTimeout(timer);
          held.delete(sessionID);
          resolve(passed);
        };
        const timer = setTimeout(() => settle(true), HOLD_MS);
        held.set(sessionID, () => settle(false));
      });
    }

    await ctx.experimental.push.hook("send", async (event) => {
      if (event.type !== "turn") return;
      if (event.data.outcome === "failed") {
        event.attention = true;
        return;
      }
      // Each background job starts another turn when it ends, which is the one to
      // hear about. A dev server never ends, so its session never sends one.
      if (event.data.background || !(await hold(event.sessionID)) || !(await screenLocked())) {
        event.skip = true;
        return;
      }
      event.attention = true;
    });

    const controller = new AbortController();
    void (async () => {
      const events = ctx.event.subscribe({
        types: ["session.execution.started"],
        signal: controller.signal,
      });
      for await (const event of events) held.get(event.data.sessionID)?.();
    })().catch((error) => {
      if (!controller.signal.aborted) console.error("hold-finished-pushes: lost the event stream", error);
    });

    return () => {
      controller.abort();
      for (const drop of [...held.values()]) drop();
    };
  },
};
