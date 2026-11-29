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
  try {
    const mod = await import(moduleUrl);
    parentPort.postMessage({ type: "started", callId });
    if (typeof mod[fnName] !== "function") {
      return { kind: "undef", module: moduleName, function: fnName, arity: 0 };
    }

    const result = await mod[fnName]();
    if (checkResults && Result$isError(result)) {
      return {
        kind: "error_return",
        reason: stringInspect(Result$Error$0(result)),
      };
    }

    return { kind: "ran" };
  } catch (e) {
    if (e && typeof e === "object" && SKIP_SYMBOL in e) {
      return { kind: "skip" };
    }

    if (e instanceof Error && e.gleam_error) {
      return { kind: "gleam_error", error: normalizeGleamError(e) };
    }

    return {
      kind: "js_error",
      is_nullish: e == null,
      code: typeof e?.code === "string" ? e.code : "",
      name: typeof e?.name === "string" ? e.name : "",
      message: e == null ? String(e) : describeError(e),
      stack: typeof e?.stack === "string" ? e.stack : "",
    };
  }
}

parentPort.on("message", async (msg) => {
  if (msg.type !== "run") {
    return;
  }

  let result;
  try {
    result = await runTest(msg);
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

  await new Promise((resolve) => process.stdout.write("", resolve));
  await new Promise((resolve) => process.stderr.write("", resolve));

  parentPort.postMessage({
    type: "result",
    callId: msg.callId,
    result,
  });
});

parentPort.postMessage({ type: "ready" });
