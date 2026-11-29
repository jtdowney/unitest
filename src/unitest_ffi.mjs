import process from "node:process";
import { Worker } from "node:worker_threads";

import {
  Result$Error$0,
  Result$isError,
  Result$Ok$0,
  toList,
} from "./gleam.mjs";
import { resolve_package_name as resolvePackageName } from "./unitest.mjs";
import {
  from_dynamic as decodeTestRunResult,
  parse_js_stack as parseJsStack,
} from "./unitest/internal/outcome.mjs";
import {
  for_each_action as forEachAction,
  init as poolInit,
  on_test_finished as onTestFinished,
  on_test_started as onTestStarted,
  on_worker_exited as onWorkerExited,
  on_worker_ready as onWorkerReady,
  on_worker_timed_out as onWorkerTimedOut,
} from "./unitest/internal/pool.mjs";

const SKIP_SYMBOL = Symbol.for("gleam_unitest_skip");
const MIN_LOAD_TIMEOUT_MS = 10_000;

function nowMs() {
  return Math.round(performance.now());
}

export function newlinePositions(source) {
  const positions = [];
  for (
    let i = source.indexOf("\n");
    i !== -1;
    i = source.indexOf("\n", i + 1)
  ) {
    positions.push(i);
  }

  return toList(positions);
}

export function halt(code) {
  process.stdout.write("", () =>
    process.stderr.write("", () => process.exit(code)),
  );
}

export function skip() {
  throw { [SKIP_SYMBOL]: true };
}

export function executePool(
  jobs,
  workers,
  checkResults,
  timeoutMs,
  onResult,
  onDone,
) {
  const pkg = resolvePackageName("gleam.toml");
  if (Result$isError(pkg)) {
    process.stderr.write(`${Result$Error$0(pkg)}\n`);
    halt(1);
    return;
  }
  const packageName = Result$Ok$0(pkg);

  const workerUrl = new URL("./unitest_worker_ffi.mjs", import.meta.url);
  const workersById = new Map();
  let state = null;
  let halting = false;

  function retireWorker(workerId) {
    const entry = workersById.get(workerId);
    if (!entry) {
      return null;
    }
    workersById.delete(workerId);
    clearTimeout(entry.timer);
    entry.timer = null;
    return entry;
  }

  function step(update) {
    const [nextState, actions] = update(state);
    state = nextState;
    forEachAction(actions, onResult, spawnWorker, runTest, killWorker, onDone);
  }

  function handleCrash(entry, workerId, reason, stack) {
    if (workersById.get(workerId) !== entry) {
      return;
    }

    retireWorker(workerId);
    step((s) => onWorkerExited(s, workerId, reason, stack, nowMs()));
  }

  function spawnWorker(workerId) {
    if (halting) {
      return;
    }

    let worker;
    try {
      worker = new Worker(workerUrl, { type: "module" });
    } catch (err) {
      halting = true;
      process.stderr.write(
        `Error: Failed to start test worker: ${err?.message || String(err)}\n`,
      );
      halt(1);
      return;
    }
    const entry = { worker, timer: null, callId: null, timeoutMs: 0 };
    workersById.set(workerId, entry);

    worker.on("message", (msg) => {
      if (workersById.get(workerId) !== entry) {
        return;
      }

      if (!msg || typeof msg !== "object") {
        return;
      }

      if (msg.type === "ready") {
        step((s) => onWorkerReady(s, workerId, nowMs()));
      } else if (msg.type === "started") {
        if (entry.callId === null || msg.callId !== entry.callId) {
          return;
        }

        clearTimeout(entry.timer);
        entry.timer = null;
        state = onTestStarted(state, workerId, msg.callId, nowMs());
        if (entry.timeoutMs > 0) {
          const callId = entry.callId;
          entry.timer = setTimeout(() => {
            if (workersById.get(workerId) !== entry) {
              return;
            }
            step((s) => onWorkerTimedOut(s, workerId, callId, nowMs()));
          }, entry.timeoutMs);
        }
      } else if (msg.type === "result") {
        if (entry.callId === null || msg.callId !== entry.callId) {
          return;
        }

        clearTimeout(entry.timer);
        entry.timer = null;
        entry.callId = null;
        entry.timeoutMs = 0;
        const outcome = decodeTestRunResult(msg.result);
        const now = nowMs();
        step((s) => onTestFinished(s, workerId, msg.callId, outcome, now, now));
      }
    });

    worker.on("error", (err) => {
      const reason = `Worker crashed: ${err?.message || String(err)}`;
      const stack = parseJsStack(
        typeof err?.stack === "string" ? err.stack : "",
      );

      handleCrash(entry, workerId, reason, stack);
    });

    worker.on("exit", (code) => {
      handleCrash(
        entry,
        workerId,
        `Worker exited unexpectedly with code ${code}`,
        toList([]),
      );
    });
  }

  function runTest(
    workerId,
    callId,
    moduleName,
    fnName,
    testCheckResults,
    testTimeoutMs,
  ) {
    const entry = workersById.get(workerId);
    if (!entry) {
      return;
    }
    entry.callId = callId;
    entry.timeoutMs = testTimeoutMs;
    if (testTimeoutMs > 0) {
      const loadTimeoutMs = Math.max(testTimeoutMs, MIN_LOAD_TIMEOUT_MS);
      entry.timer = setTimeout(() => {
        if (workersById.get(workerId) !== entry || entry.callId !== callId) {
          return;
        }
        killWorker(workerId);
        step((s) =>
          onWorkerExited(
            s,
            workerId,
            `Timed out loading module ${moduleName} after ${loadTimeoutMs}ms`,
            toList([]),
            nowMs(),
          ),
        );
      }, loadTimeoutMs);
    }
    entry.worker.postMessage({
      type: "run",
      callId,
      moduleUrl: new URL(`../${packageName}/${moduleName}.mjs`, import.meta.url)
        .href,
      moduleName,
      fnName,
      checkResults: testCheckResults,
    });
  }

  function killWorker(workerId) {
    const entry = retireWorker(workerId);
    if (entry) {
      entry.worker.unref();
      entry.worker.terminate().catch(() => {});
    }
  }

  step(() => poolInit(jobs, workers, checkResults, timeoutMs, nowMs()));
}
