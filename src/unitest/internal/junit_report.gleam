import gleam/float
import gleam/int
import gleam/list
import gleam/option
import gleam/string
import gleam/string_tree
import gleam/time/duration.{type Duration}
import unitest/internal/discovery
import unitest/internal/format
import unitest/internal/outcome
import unitest/internal/test_failure.{type TestFailure}
import xmb

pub fn encode(
  results: List(outcome.TestResult),
  runtime runtime: Duration,
) -> String {
  let sorted =
    list.sort(results, fn(a, b) { discovery.compare(a.item, b.item) })

  let #(tests, failures, skipped, _) = summarize(sorted)
  let suites =
    sorted
    |> list.chunk(fn(result) { result.item.module })
    |> list.map(encode_suite)

  [
    xmb.x(
      "testsuites",
      [
        attr("name", "unitest"),
        attr("tests", int.to_string(tests)),
        attr("failures", int.to_string(failures)),
        attr("errors", "0"),
        attr("skipped", int.to_string(skipped)),
        attr("time", format_duration(runtime)),
      ],
      suites,
    ),
  ]
  |> xmb.render
  |> string_tree.to_string
}

fn summarize(results: List(outcome.TestResult)) -> #(Int, Int, Int, Duration) {
  let zero = duration.milliseconds(0)
  list.fold(results, #(0, 0, 0, zero), fn(acc, result) {
    let #(tests, failures, skipped, total_duration) = acc
    let #(f, s) = case result.outcome {
      outcome.Passed -> #(0, 0)
      outcome.Failed(_) -> #(1, 0)
      outcome.Skipped -> #(0, 1)
    }
    let #(seconds, _) = duration.to_seconds_and_nanoseconds(result.duration)
    let clamped = case seconds < 0 {
      True -> zero
      False -> result.duration
    }
    #(
      tests + 1,
      failures + f,
      skipped + s,
      duration.add(total_duration, clamped),
    )
  })
}

fn encode_suite(results: List(outcome.TestResult)) -> xmb.Xml {
  let suite_name = case results {
    [first, ..] -> first.item.module
    [] -> ""
  }
  let #(tests, failures, skipped, suite_duration) = summarize(results)

  xmb.x(
    "testsuite",
    [
      attr("name", suite_name),
      attr("tests", int.to_string(tests)),
      attr("failures", int.to_string(failures)),
      attr("errors", "0"),
      attr("skipped", int.to_string(skipped)),
      attr("time", format_duration(suite_duration)),
    ],
    list.map(results, encode_testcase),
  )
}

fn encode_testcase(result: outcome.TestResult) -> xmb.Xml {
  let #(file, line) = testcase_location(result)
  let location_attrs = case file, line > 0 {
    "", _ -> []
    _, True -> [attr("file", file), attr("line", int.to_string(line))]
    _, False -> [attr("file", file)]
  }
  let attrs =
    list.append(
      [
        attr("classname", result.item.module),
        attr("name", result.item.name),
        attr("time", format_duration(result.duration)),
      ],
      location_attrs,
    )

  let children = case result.outcome {
    outcome.Passed -> []
    outcome.Skipped -> [xmb.x("skipped", [], [])]
    outcome.Failed(error) -> [encode_failure(error)]
  }

  xmb.x("testcase", attrs, children)
}

fn testcase_location(result: outcome.TestResult) -> #(String, Int) {
  case result.outcome {
    outcome.Failed(test_failure.TestFailure(
      location: option.Some(test_failure.SourceLocation(file:, line:)),
      ..,
    )) -> #(file, line)
    outcome.Failed(_) | outcome.Passed | outcome.Skipped -> #(
      result.item.file_path,
      result.item.line_span.start_line,
    )
  }
}

fn encode_failure(error: TestFailure) -> xmb.Xml {
  let full_message = test_failure.message_text(error)
  let #(first_line, extra_message) = case
    string.split_once(full_message, "\n")
  {
    Ok(#(first, _)) -> #(first, full_message)
    Error(Nil) -> #(full_message, "")
  }
  let location = case error.location {
    option.None -> ""
    option.Some(test_failure.SourceLocation(file:, line:)) ->
      file <> ":" <> int.to_string(line)
  }
  let details = test_failure.details_text(error.kind)
  let body = format.join_present([location, extra_message, details], "\n")
  let kind = test_failure.kind_name(error.kind)

  let children = case body {
    "" -> []
    _ -> [xmb.text(body)]
  }

  xmb.x("failure", [attr("type", kind), attr("message", first_line)], children)
}

fn format_duration(value: Duration) -> String {
  value
  |> duration.to_seconds
  |> float.max(0.0)
  |> float.to_precision(3)
  |> float.to_string
}

fn attr(name: String, value: String) -> #(String, String) {
  #(name, value |> xmb.escape |> string.replace("\"", "&quot;"))
}
