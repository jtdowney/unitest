import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { isMainThread as mainThread } from "node:worker_threads";

import { toList } from "./gleam.mjs";
import { execute_plan as executePlan } from "./unitest.mjs";

export function runPlanSync(
  plan,
  workers,
  checkResults,
  timeoutMs,
  onResult,
  callback,
) {
  return new Promise((resolve, reject) => {
    let doneCount = 0;
    executePlan(
      plan,
      workers,
      checkResults,
      timeoutMs,
      onResult,
      (results, runtimeMs) => {
        doneCount += 1;
        if (doneCount > 1) {
          reject(new Error("on_done called more than once"));
          return;
        }
        try {
          resolve(callback(results, runtimeMs));
        } catch (err) {
          reject(err);
        }
      },
    );
  });
}

export function busySpin(ms) {
  const deadline = performance.now() + ms;
  while (performance.now() < deadline) {
    // Synchronous spin to verify parent worker termination
  }
}

function trackerEnvKey(key) {
  return `UNITEST_CONCURRENCY_LOG_${key}`;
}

export function resetConcurrencyTracker(key) {
  const filePath = path.join(
    os.tmpdir(),
    `unitest-concurrency-${key}-${process.pid}-${Date.now()}-${Math.random().toString(36).slice(2)}.log`,
  );
  fs.writeFileSync(filePath, "", "utf8");
  process.env[trackerEnvKey(key)] = filePath;
}

export async function enterConcurrentFixture(key, sleepMs) {
  const filePath = process.env[trackerEnvKey(key)];
  const start = process.hrtime.bigint();
  await sleep(sleepMs);
  const end = process.hrtime.bigint();
  fs.appendFileSync(filePath, `${start},${end}\n`, "utf8");
}

export function maxObservedConcurrency(key) {
  const envKey = trackerEnvKey(key);
  const filePath = process.env[envKey];
  delete process.env[envKey];
  const content = fs.readFileSync(filePath, "utf8");
  fs.unlinkSync(filePath);

  const events = [];
  for (const line of content.split("\n")) {
    if (!line) {
      continue;
    }
    const [startStr, endStr] = line.split(",");
    events.push({ ts: BigInt(startStr), delta: 1 });
    events.push({ ts: BigInt(endStr), delta: -1 });
  }
  events.sort((a, b) => {
    if (a.ts !== b.ts) {
      return a.ts < b.ts ? -1 : 1;
    }
    return a.delta - b.delta;
  });

  let current = 0;
  let max = 0;
  for (const ev of events) {
    current += ev.delta;
    max = Math.max(max, current);
  }
  return max;
}

export function newCollector() {
  return [];
}

export function recordItem(collector, item) {
  collector.push(item);
}

export function collectedItems(collector) {
  return toList(collector);
}

export function scheduleStaleMessages() {}

const memory = new Map();

export function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export function exitWorker() {
  process.exit(1);
}

export function isMainThread() {
  return mainThread;
}

export async function rememberLater(key, ms) {
  await sleep(ms);
  memory.set(key, true);
}

export async function expectCleanAfter(key, ms) {
  await sleep(ms);
  if (memory.get(key) === true) {
    throw new Error("state leaked from a timed-out test");
  }
}

export function spawnLateCrash() {}

export function blockingSyncSleep(ms) {
  spawnSync(process.execPath, ["-e", `setTimeout(() => {}, ${ms})`]);
}
