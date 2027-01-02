// Plays a present daily run, a missing one and a GitHub that does not answer at
// uptime-heartbeat.mjs. No network and no waiting: fetch and sleep are stand-ins.
//
// Usage, from the repository root:
//
//   node --test deploy/test-uptime-heartbeat.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { checkHeartbeat, dueWindow, HEARTBEAT_HOUR_UTC } from "./uptime-heartbeat.mjs";
import { runOnce } from "./uptime-worker/src/index.js";

const ENV = { GITHUB_TOKEN: "test-token-not-real", GITHUB_REPOSITORY: "owner/name" };
const at = (day, hour, minute = 0, second = 0) =>
  Date.UTC(2026, 10, day, hour, minute, second);

// answers: one entry per request, a function that returns a Response or throws.
// The last one repeats.
function fakeDeps(...answers) {
  const calls = { requests: [], sleeps: 0, log: [] };
  return {
    calls,
    deps: {
      fetch: async (url, init) => {
        const answer = answers[Math.min(calls.requests.length, answers.length - 1)];
        calls.requests.push({ url: new URL(url), init });
        return answer();
      },
      sleep: async () => {
        calls.sleeps++;
      },
      log: (line) => calls.log.push(line),
    },
  };
}

const count = (n) => () => Response.json({ total_count: n, workflow_runs: [] });
const status = (code) => () => new Response("{}", { status: code });

// A stand-in GitHub that holds these runs and applies the created filter.
function githubWith(...startedAt) {
  const { calls, deps } = fakeDeps(count(0));
  deps.fetch = async (url) => {
    const [from, to] = new URL(url).searchParams.get("created").split("..").map(Date.parse);
    return count(startedAt.filter((ms) => ms >= from && ms <= to).length)();
  };
  return { calls, deps };
}

test("today's run is there: passes", async () => {
  const { deps } = githubWith(at(21, 8, 0, 15));
  assert.equal(await checkHeartbeat(at(21, 12), ENV, deps), true);
});

test("the newest run is a day too old: fails and says so", async () => {
  const { calls, deps } = githubWith(at(20, 8, 0, 15));
  assert.equal(await checkHeartbeat(at(21, 12), ENV, deps), false);
  assert.match(calls.log.at(-1), /^MISSING: .*2026-11-21T08:00:00Z/);
});

test("a run started at another hour does not count", async () => {
  const { deps } = githubWith(at(21, 7, 59, 59), at(21, 9), at(21, 11));
  assert.equal(await checkHeartbeat(at(21, 12), ENV, deps), false);
});

test("today's run is due from 09:00, not before", () => {
  const yesterday = { from: "2026-11-20T08:00:00Z", to: "2026-11-20T08:59:59Z" };
  const today = { from: "2026-11-21T08:00:00Z", to: "2026-11-21T08:59:59Z" };
  assert.deepEqual(dueWindow(at(21, 0)), yesterday);
  assert.deepEqual(dueWindow(at(21, 8, 59, 59)), yesterday);
  assert.deepEqual(dueWindow(at(21, 9)), today);
  assert.deepEqual(dueWindow(at(21, 23, 59, 59)), today);
});

test("the window crosses a year end", () => {
  assert.equal(dueWindow(Date.UTC(2027, 0, 1, 3)).from, "2026-12-31T08:00:00Z");
});

test("asks only for runs of the uptime workflow started through the API", async () => {
  const { calls, deps } = fakeDeps(count(1));
  await checkHeartbeat(at(21, 12), ENV, deps);
  const { url, init } = calls.requests[0];
  assert.equal(url.origin, "https://api.github.com");
  assert.equal(url.pathname, "/repos/owner/name/actions/workflows/uptime.yml/runs");
  assert.equal(url.searchParams.get("event"), "workflow_dispatch");
  assert.equal(url.searchParams.get("branch"), "main");
  assert.equal(init.method, undefined);
  assert.equal(init.headers.authorization, `Bearer ${ENV.GITHUB_TOKEN}`);
});

test("one failed answer from GitHub is tried again", async () => {
  const { calls, deps } = fakeDeps(status(502), count(1));
  assert.equal(await checkHeartbeat(at(21, 12), ENV, deps), true);
  assert.equal(calls.requests.length, 2);
  assert.equal(calls.sleeps, 1);
});

for (const [name, answer] of [
  ["HTTP 403", status(403)],
  ["a body without a count", status(200)],
  ["a body that is not JSON", () => new Response("<html>")],
  ["no answer", () => { throw new TypeError("fetch failed"); }],
  ["an error that quotes the token", () => { throw new TypeError(ENV.GITHUB_TOKEN); }],
]) {
  test(`${name} every time: fails after three tries, without the token in the log`, async () => {
    const { calls, deps } = fakeDeps(answer);
    assert.equal(await checkHeartbeat(at(21, 12), ENV, deps), false);
    assert.equal(calls.requests.length, 3);
    assert.equal(calls.sleeps, 2);
    assert.match(calls.log.at(-1), /^UNKNOWN: /);
    assert.ok(!calls.log.join("\n").includes(ENV.GITHUB_TOKEN));
  });
}

test("no token: fails without a request", async () => {
  const { calls, deps } = fakeDeps(count(1));
  assert.equal(await checkHeartbeat(at(21, 12), { ...ENV, GITHUB_TOKEN: "" }, deps), false);
  assert.equal(calls.requests.length, 0);
});

// Runs the script the way the workflow does. The answer comes from a preloaded
// stand-in for fetch, so this covers the exit code without a network.
function runScript(totalCount) {
  const preload = `globalThis.fetch = async () => Response.json({ total_count: ${totalCount} });`;
  const script = fileURLToPath(new URL("./uptime-heartbeat.mjs", import.meta.url));
  return spawnSync(
    process.execPath,
    ["--import", `data:text/javascript,${encodeURIComponent(preload)}`, script],
    { env: { ...process.env, ...ENV }, encoding: "utf8" },
  );
}

test("the script exits 0 when the run is there and 1 when it is missing", () => {
  const present = runScript(1);
  assert.equal(present.status, 0, present.stderr);
  assert.match(present.stdout, /^OK: /);
  const missing = runScript(0);
  assert.equal(missing.status, 1, missing.stderr);
  assert.match(missing.stdout, /^MISSING: /);
});

test("the Worker starts its daily run in the hour this check looks at", async () => {
  const worker = {
    fetch: async (url) =>
      url.startsWith("https://api.github.com/")
        ? new Response(null, { status: 204 })
        : Response.json({ status: "UP" }),
    sleep: async () => {},
    log: () => {},
  };
  const when = at(21, HEARTBEAT_HOUR_UTC);
  assert.equal(await runOnce(when, { GITHUB_TOKEN: "test-token-not-real" }, worker), "heartbeat");
});
