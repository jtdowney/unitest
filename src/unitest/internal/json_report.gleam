import gleam/json.{type Json}
import gleam/list
import gleam/option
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
      let #(file, line) = case error.location {
        option.Some(test_failure.SourceLocation(file:, line:)) -> #(file, line)
        option.None -> #("", 0)
      }
      let details = case test_failure.details_text(error.kind) {
        "" -> []
        text -> [#("details", json.string(text))]
      }
      [
        #("outcome", json.string("failed")),
        #("kind", json.string(test_failure.kind_name(error.kind))),
        #("message", json.string(test_failure.message_text(error))),
        #("file", json.string(file)),
        #("line", json.int(line)),
        ..details
      ]
    }
  }

  json.object(list.append(base, extra))
}
