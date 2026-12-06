import process from "node:process";
import { parentPort } from "node:worker_threads";

import { inspect as stringInspect } from "../gleam_stdlib/gleam/string.mjs";
import { Result$Error$0, Result$isError } from "./gleam.mjs";

const SKIP_SYMBOL = Symbol.for("gleam_unitest_skip");

function describeError(error) {
  if (typeof error?.message === "string" && error.message !== "") {
    return error.message;
  }

  return stringInspect(error);
}

function normalizeField(key, val) {
  if (key === "value") {
    return stringInspect(val);
  }

  if ((key === "left" || key === "right") && val && typeof val === "object") {
    return normalizeGleamError(val);
  }

  if (key === "arguments" && Array.isArray(val)) {
    return val.map((arg) => {
      if (arg && typeof arg === "object") {
        return normalizeGleamError(arg);
      }

      return { kind: "unevaluated" };
    });
  }

  return val;
}

function normalizeGleamError(obj) {
  const entries = Object.entries(obj).map(([k, v]) => [
    k,
    normalizeField(k, v),
  ]);

  if (obj instanceof Error) {
    entries.push(["message", obj.message]);
  }

  return Object.fromEntries(entries);
}

async function runTest({
  moduleUrl,
  fnName,
  checkResults,
  moduleName,
  callId,
}) {
  let startedAt = null;
  const elapsed = () =>
    startedAt === null
      ? null
      : Math.max(0, Math.round(performance.now() - startedAt));

  try {
    const mod = await import(moduleUrl);
    startedAt = performance.now();
    parentPort.postMessage({ type: "started", callId });
    if (typeof mod[fnName] !== "function") {
      return {
        result: {
          kind: "undef",
          module: moduleName,
          function: fnName,
          arity: 0,
        },
        elapsedMs: elapsed(),
      };
    }

    const result = await mod[fnName]();
    const elapsedMs = elapsed();
    if (checkResults && Result$isError(result)) {
      return {
        result: {
          kind: "error_return",
          reason: stringInspect(Result$Error$0(result)),
        },
        elapsedMs,
      };
    }

    return { result: { kind: "ran" }, elapsedMs };
  } catch (e) {
    const elapsedMs = elapsed();
    if (e && typeof e === "object" && SKIP_SYMBOL in e) {
      return { result: { kind: "skip" }, elapsedMs };
    }

    if (e instanceof Error && e.gleam_error) {
      return {
        result: { kind: "gleam_error", error: normalizeGleamError(e) },
        elapsedMs,
      };
    }

    return {
      result: {
        kind: "js_error",
        is_nullish: e == null,
        code: typeof e?.code === "string" ? e.code : "",
        name: typeof e?.name === "string" ? e.name : "",
        message: e == null ? String(e) : describeError(e),
        stack: typeof e?.stack === "string" ? e.stack : "",
      },
      elapsedMs,
    };
  }
}

parentPort.on("message", async (msg) => {
  if (msg.type !== "run") {
    return;
  }

  let result;
  let elapsedMs = null;
  try {
    ({ result, elapsedMs } = await runTest(msg));
  } catch (error) {
    result = {
      kind: "js_error",
      is_nullish: false,
      code: "",
      name: "Error",
      message: `Worker test execution failed: ${describeError(error)}`,
      stack: "",
    };
  }

  if (elapsedMs !== null) {
    parentPort.postMessage({
      type: "completed",
      callId: msg.callId,
      elapsedMs,
    });
  }

  await new Promise((resolve) => process.stdout.write("", resolve));
  await new Promise((resolve) => process.stderr.write("", resolve));

  parentPort.postMessage({
    type: "result",
    callId: msg.callId,
    result,
    elapsedMs,
  });
});

parentPort.postMessage({ type: "ready" });
