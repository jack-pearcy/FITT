// Fails when the uptime Worker's daily run is missing.
//
// The Worker in deploy/uptime-worker starts the Uptime workflow once a day even
// when the service is up. An outage alarm takes the same path, so a day without
// that run means an outage might not be reported either. The Worker cannot
// report its own silence. This check runs on GitHub's own schedule instead, and
// its failed run sends the usual notification.
//
// Usage (GITHUB_TOKEN needs "actions: read", GITHUB_REPOSITORY is owner/name):
//
//   node deploy/uptime-heartbeat.mjs
//
// Exit 0 when the newest daily run that is due exists. Exit 1 when it is
// missing, or when GitHub did not give a usable answer in three tries: a check
// that cannot see must not pass.
//
// Known limit: any run started by hand or by an outage in the same hour counts
// as the daily run. An outage run proves the path works. A manual one can hide
// a missing run for one day.
//
// After the Worker is repaired this check stays red until its next daily run.
import { pathToFileURL } from "node:url";

// The same hour as HEARTBEAT_HOUR_UTC in the Worker. The tests compare them.
export const HEARTBEAT_HOUR_UTC = 8;

const HOUR_MS = 60 * 60 * 1000;
const DAY_MS = 24 * HOUR_MS;
const ATTEMPTS = 3;
const WAIT_MS = 20_000;
const TIMEOUT_MS = 10_000;

const isoSeconds = (ms) => new Date(ms).toISOString().replace(".000Z", "Z");

// The hour in which the newest daily run that is due must have started. A run
// is due once its hour is over, so a check at 08:01 does not raise an alarm.
export function dueWindow(now) {
  const day = new Date(now - HOUR_MS * (HEARTBEAT_HOUR_UTC + 1));
  const start = Date.UTC(
    day.getUTCFullYear(),
    day.getUTCMonth(),
    day.getUTCDate(),
    HEARTBEAT_HOUR_UTC,
  );
  return { from: isoSeconds(start), to: isoSeconds(start + HOUR_MS - 1000) };
}

// An answer from GitHub that cannot be used. Its message is safe to log.
class NoAnswer extends Error {}

// How many runs were started through the API in the window. Throws when GitHub
// gives no usable answer.
async function countRuns(window, env, deps) {
  const query = new URLSearchParams({
    event: "workflow_dispatch",
    branch: "main",
    created: `${window.from}..${window.to}`,
    per_page: "1",
  });
  const response = await deps.fetch(
    `https://api.github.com/repos/${env.GITHUB_REPOSITORY}` +
      `/actions/workflows/uptime.yml/runs?${query}`,
    {
      headers: {
        accept: "application/vnd.github+json",
        authorization: `Bearer ${env.GITHUB_TOKEN}`,
        "user-agent": "fitt-uptime-heartbeat",
      },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    },
  );
  if (response.status !== 200) {
    throw new NoAnswer(`HTTP ${response.status}`);
  }
  const body = await response.json().catch(() => null);
  if (!Number.isInteger(body?.total_count)) {
    throw new NoAnswer("HTTP 200, but no run count in the body");
  }
  return body.total_count;
}

// Returns true when the daily run is there. Logs one line per finding.
export async function checkHeartbeat(now, env, deps) {
  if (!env.GITHUB_TOKEN || !env.GITHUB_REPOSITORY) {
    deps.log("GITHUB_TOKEN and GITHUB_REPOSITORY must be set.");
    return false;
  }
  const window = dueWindow(now);
  for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
    try {
      const count = await countRuns(window, env, deps);
      if (count > 0) {
        deps.log(`OK: the daily run from ${window.from} is there.`);
        return true;
      }
      deps.log(
        `MISSING: no daily run between ${window.from} and ${window.to}. ` +
          "The outage alarm may not work. Check the uptime Worker's log. " +
          "After a repair, this stays red until the next daily run.",
      );
      return false;
    } catch (error) {
      // Any other error is logged by name only: its message could quote the
      // request headers, and the token is in them.
      const detail = error instanceof NoAnswer ? error.message : `no answer (${error.name})`;
      deps.log(`Attempt ${attempt} of ${ATTEMPTS}: ${detail}`);
    }
    if (attempt < ATTEMPTS) {
      await deps.sleep(WAIT_MS);
    }
  }
  deps.log("UNKNOWN: GitHub did not say whether the daily run is there.");
  return false;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const ok = await checkHeartbeat(Date.now(), process.env, {
    fetch: (url, init) => fetch(url, init),
    sleep: (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
    log: (line) => console.log(line),
  });
  process.exitCode = ok ? 0 : 1;
}
