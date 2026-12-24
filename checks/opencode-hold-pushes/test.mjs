// Runs the plugin against a stand-in for OpenCode's plugin context, with a
// stand-in `systemctl` on PATH that answers from $LOCKED.
import assert from "node:assert/strict";
import { beforeEach, mock, test } from "node:test";
import { setImmediate as tick } from "node:timers/promises";

const { default: plugin } = await import(process.env.PLUGIN);

const HELD = 5 * 60_000;
let send, start, cleanup;

beforeEach(async () => {
  mock.timers.reset();
  mock.timers.enable({ apis: ["setTimeout"] });
  process.env.LOCKED = "yes";

  const queue = [];
  let wake = () => {};
  start = async (sessionID) => {
    queue.push({ type: "session.execution.started", data: { sessionID } });
    wake();
    await tick();
  };
  cleanup = await plugin.setup({
    experimental: { push: { hook: async (_name, callback) => void (send = callback) } },
    event: {
      async *subscribe() {
        for (;;) {
          while (queue.length) yield queue.shift();
          await new Promise((resolve) => (wake = resolve));
        }
      },
    },
  });
});

const turn = (data = {}, sessionID = "ses_1") => ({
  type: "turn",
  sessionID,
  attention: false,
  skip: false,
  data: { outcome: "succeeded", ...data },
});

async function run(event, { pass = HELD } = {}) {
  let done = false;
  const sent = send(event).then(() => (done = true));
  await tick();
  assert.equal(done, false, "was not held");
  mock.timers.tick(pass);
  await sent;
  return event;
}

const isSent = (event) => assert.deepEqual([event.skip, event.attention], [false, true]);
const isDropped = (event) => assert.equal(event.skip, true);

test("a finished turn is sent when the screen is locked", async () => {
  isSent(await run(turn()));
});

test("a finished turn is dropped when the screen is not locked", async () => {
  process.env.LOCKED = "no";
  isDropped(await run(turn()));
});

test("the lock is looked at after the wait, not before", async () => {
  process.env.LOCKED = "no";
  const event = turn();
  const sent = send(event);
  await tick();
  process.env.LOCKED = "yes";
  mock.timers.tick(HELD);
  await sent;
  isSent(event);
});

test("a finished turn is sent when systemctl cannot run", async () => {
  const path = process.env.PATH;
  process.env.PATH = "/nonexistent";
  try {
    isSent(await run(turn()));
  } finally {
    process.env.PATH = path;
  }
});

test("a session that starts again drops its held push, and no other", async () => {
  const again = turn();
  const other = turn({}, "ses_2");
  const sent = [send(again), send(other)];
  await tick();
  await start("ses_1");
  await sent[0];
  isDropped(again);
  mock.timers.tick(HELD);
  await sent[1];
  isSent(other);
});

test("waiting on a background job is dropped at once", async () => {
  const event = turn({ background: { shell: 1 } });
  await send(event);
  isDropped(event);
});

test("a failed turn is sent at once", async () => {
  const event = turn({ outcome: "failed", background: { shell: 1 } });
  await send(event);
  isSent(event);
});

test("permission requests and questions are left alone", async () => {
  for (const type of ["permission", "form"]) {
    const event = { type, sessionID: "ses_1", attention: true, skip: false, data: {} };
    await send(event);
    isSent(event);
  }
});

test("unloading drops what is held", async () => {
  const event = turn();
  const sent = send(event);
  await tick();
  cleanup();
  await sent;
  isDropped(event);
});
