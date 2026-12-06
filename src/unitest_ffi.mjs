import process from "node:process";
import { clearImmediate, setImmediate } from "node:timers";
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
  Timeout$isTimeout,
  Timeout$Timeout$0,
} from "./unitest/internal/pool.mjs";

const SKIP_SYMBOL = Symbol.for("gleam_unitest_skip");
const MIN_LOAD_TIMEOUT_MS = 10_000;

function nowMs() {
  return Math.round(performance.now());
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
  timeout,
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

  function clearTimers(entry) {
    if (entry.timer !== null) {
      clearTimeout(entry.timer);
      entry.timer = null;
    }

    if (entry.timeoutImmediate !== null) {
      clearImmediate(entry.timeoutImmediate);
      entry.timeoutImmediate = null;
    }
  }

  function retireWorker(workerId) {
    const entry = workersById.get(workerId);
    if (!entry) {
      return null;
    }
    workersById.delete(workerId);
    clearTimers(entry);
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

    const entry = {
      worker,
      timer: null,
      timeoutImmediate: null,
      callId: null,
      startedAt: null,
      timeoutMs: null,
    };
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

        clearTimers(entry);
        const startedAt = nowMs();
        entry.startedAt = startedAt;
        state = onTestStarted(state, workerId, msg.callId, startedAt);

        if (entry.timeoutMs !== null) {
          const callId = entry.callId;
          entry.timer = setTimeout(() => {
            entry.timer = null;
            if (
              workersById.get(workerId) !== entry ||
              entry.callId !== callId
            ) {
              return;
            }

            entry.timeoutImmediate = setImmediate(() => {
              entry.timeoutImmediate = null;
              if (
                workersById.get(workerId) !== entry ||
                entry.callId !== callId
              ) {
                return;
              }

              step((s) => onWorkerTimedOut(s, workerId, callId, nowMs()));
            });
          }, entry.timeoutMs);
        }
      } else if (msg.type === "completed") {
        if (entry.callId === null || msg.callId !== entry.callId) {
          return;
        }

        clearTimers(entry);
        const elapsedMs =
          typeof msg.elapsedMs === "number" ? Math.max(0, msg.elapsedMs) : null;

        if (
          entry.startedAt !== null &&
          entry.timeoutMs !== null &&
          elapsedMs !== null &&
          elapsedMs >= entry.timeoutMs
        ) {
          entry.callId = null;
          entry.startedAt = null;
          entry.timeoutMs = null;
          step((s) => onWorkerTimedOut(s, workerId, msg.callId, nowMs()));
        }
      } else if (msg.type === "result") {
        if (entry.callId === null || msg.callId !== entry.callId) {
          return;
        }

        clearTimers(entry);
        const startedAt = entry.startedAt;
        const timeoutMs = entry.timeoutMs;
        entry.callId = null;
        entry.startedAt = null;
        entry.timeoutMs = null;

        const now = nowMs();
        const elapsedMs =
          typeof msg.elapsedMs === "number" ? Math.max(0, msg.elapsedMs) : null;

        if (
          startedAt !== null &&
          timeoutMs !== null &&
          elapsedMs !== null &&
          elapsedMs >= timeoutMs
        ) {
          step((s) => onWorkerTimedOut(s, workerId, msg.callId, now));
        } else {
          const outcome = decodeTestRunResult(msg.result);
          const completedAt =
            startedAt !== null && elapsedMs !== null
              ? startedAt + elapsedMs
              : now;
          step((s) =>
            onTestFinished(s, workerId, msg.callId, outcome, completedAt, now),
          );
        }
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
    testTimeout,
  ) {
    const entry = workersById.get(workerId);
    if (!entry) {
      return;
    }
    clearTimers(entry);
    entry.callId = callId;
    entry.startedAt = null;

    if (Timeout$isTimeout(testTimeout)) {
      const testTimeoutMs = Timeout$Timeout$0(testTimeout);
      const loadTimeoutMs = Math.max(testTimeoutMs, MIN_LOAD_TIMEOUT_MS);

      entry.timeoutMs = testTimeoutMs;
      entry.timer = setTimeout(() => {
        entry.timer = null;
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
    } else {
      entry.timeoutMs = null;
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

  step(() => poolInit(jobs, workers, checkResults, timeout, nowMs()));
}
