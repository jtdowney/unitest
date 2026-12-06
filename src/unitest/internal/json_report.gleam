import gleam/json.{type Json}
import gleam/list
import gleam/time/duration.{type Duration}
import unitest/internal/discovery
import unitest/internal/outcome
import unitest/internal/test_failure

pub fn encode(
  results: List(outcome.TestResult),
  seed seed: Int,
  runtime runtime: Duration,
) -> String {
  json.object([
    #("seed", json.int(seed)),
    #("runtime_ms", json.int(duration.to_milliseconds(runtime))),
    #(
      "tests",
      json.array(
        list.sort(results, fn(a, b) { discovery.compare(a.item, b.item) }),
        encode_test_result,
      ),
    ),
  ])
  |> json.to_string
}

fn encode_test_result(result: outcome.TestResult) -> Json {
  let base = [
    #("module", json.string(result.item.module)),
    #("function", json.string(result.item.name)),
    #("duration_ms", json.int(duration.to_milliseconds(result.duration))),
  ]

  let extra = case result.outcome {
    outcome.Passed -> [#("outcome", json.string("passed"))]
    outcome.Skipped -> [#("outcome", json.string("skipped"))]
    outcome.Failed(error) -> {
      let details = case test_failure.details_text(error.kind) {
        "" -> []
        text -> [#("details", json.string(text))]
      }
      [
        #("outcome", json.string("failed")),
        #("kind", json.string(failure_kind_name(error.kind))),
        #("message", json.string(test_failure.message_text(error))),
        #("file", json.string(error.file)),
        #("line", json.int(error.line)),
        ..details
      ]
    }
  }

  json.object(list.append(base, extra))
}

fn failure_kind_name(kind: test_failure.FailureKind) -> String {
  case kind {
    test_failure.Assert(..) -> "assert"
    test_failure.LetAssert(..) -> "let_assert"
    test_failure.Panic -> "panic"
    test_failure.Todo -> "todo"
    test_failure.Timeout(..) -> "timeout"
    test_failure.Crashed(..) -> "crashed"
    test_failure.Undef(..) -> "undef"
    test_failure.Generic -> "generic"
  }
}
