import birdie
import gleam/option
import gleam/time/duration
import unitest/internal/discovery
import unitest/internal/json_report
import unitest/internal/outcome.{type Outcome}
import unitest/internal/test_failure

fn make_test(module: String, name: String) -> discovery.Test {
  discovery.Test(
    module:,
    name:,
    tags: [],
    file_path: "test/" <> module <> ".gleam",
    line_span: discovery.LineSpan(1, 10),
  )
}

fn make_failure(
  file: String,
  line: Int,
  kind: test_failure.FailureKind,
) -> Outcome {
  outcome.Failed(test_failure.TestFailure(
    location: test_failure.location(file, line),
    kind:,
  ))
}

pub fn encode_empty_results_test() {
  json_report.encode([], seed: 42, runtime: duration.milliseconds(0))
  |> birdie.snap("json_report empty results")
}

pub fn encode_passed_and_skipped_omit_failure_fields_test() {
  let results = [
    outcome.TestResult(
      item: make_test("greeting_test", "greets_by_name_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(3),
    ),
    outcome.TestResult(
      item: make_test("greeting_test", "skipped_test"),
      outcome: outcome.Skipped,
      duration: duration.milliseconds(0),
    ),
  ]

  json_report.encode(
    results,
    seed: 1_031_209_913,
    runtime: duration.milliseconds(7),
  )
  |> birdie.snap("json_report passed and skipped omit failure fields")
}

pub fn encode_all_failure_kinds_test() {
  let results = [
    outcome.TestResult(
      item: make_test("a_test", "assert_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        10,
        test_failure.Assert(
          message: "Assertion failed",
          span: option.None,
          kind: test_failure.OtherExpression,
        ),
      ),
      duration: duration.milliseconds(1),
    ),
    outcome.TestResult(
      item: make_test("a_test", "let_assert_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        20,
        test_failure.LetAssert(
          message: "Let assert failed",
          span: option.None,
          value: "Error(Nil)",
        ),
      ),
      duration: duration.milliseconds(2),
    ),
    outcome.TestResult(
      item: make_test("a_test", "panic_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        30,
        test_failure.Panic(message: "boom"),
      ),
      duration: duration.milliseconds(3),
    ),
    outcome.TestResult(
      item: make_test("a_test", "todo_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        40,
        test_failure.Todo(message: "implement me"),
      ),
      duration: duration.milliseconds(4),
    ),
    outcome.TestResult(
      item: make_test("a_test", "timeout_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        50,
        test_failure.Timeout(timeout_ms: 500),
      ),
      duration: duration.milliseconds(500),
    ),
    outcome.TestResult(
      item: make_test("a_test", "crashed_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        60,
        test_failure.Crashed(reason: "killed", stack: [
          test_failure.StackFrame(
            module: "a_test",
            function: "crashed_test",
            arity: option.Some(0),
            location: test_failure.location("test/a_test.gleam", 61),
          ),
        ]),
      ),
      duration: duration.milliseconds(5),
    ),
    outcome.TestResult(
      item: make_test("a_test", "undef_test"),
      outcome: make_failure(
        "test/a_test.gleam",
        70,
        test_failure.Undef(module: "foo", function: "bar", arity: 1),
      ),
      duration: duration.milliseconds(6),
    ),
    outcome.TestResult(
      item: make_test("a_test", "generic_test"),
      outcome: make_failure(
        "test\\a_test.gleam",
        80,
        test_failure.Generic(
          message: "Test returned Error: \"bad\"\nnext\\line",
        ),
      ),
      duration: duration.milliseconds(7),
    ),
  ]

  json_report.encode(results, seed: 99, runtime: duration.milliseconds(528))
  |> birdie.snap("json_report all failure kinds")
}

pub fn encode_sorts_by_module_then_function_test() {
  let results = [
    outcome.TestResult(
      item: make_test("wobble_test", "a_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: make_test("wibble_test", "b_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: make_test("wibble_test", "a_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(0),
    ),
  ]

  json_report.encode(results, seed: 1, runtime: duration.milliseconds(0))
  |> birdie.snap("json_report sorts by module then function")
}

pub fn encode_includes_failure_details_test() {
  let results = [
    outcome.TestResult(
      item: make_test("wibble_test", "binary_assert_test"),
      outcome: make_failure(
        "test/wibble_test.gleam",
        10,
        test_failure.Assert(
          message: "Assertion failed",
          span: option.None,
          kind: test_failure.BinaryOperator(
            operator: "==",
            left: test_failure.Expression("2"),
            right: test_failure.Literal("3"),
          ),
        ),
      ),
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: make_test("wibble_test", "let_assert_test"),
      outcome: make_failure(
        "test/wibble_test.gleam",
        20,
        test_failure.LetAssert(
          message: "Let assert failed",
          span: option.None,
          value: "Error(Nil)",
        ),
      ),
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: make_test("wibble_test", "panic_test"),
      outcome: make_failure(
        "test/wibble_test.gleam",
        30,
        test_failure.Panic(message: "wobble"),
      ),
      duration: duration.milliseconds(0),
    ),
  ]

  json_report.encode(results, seed: 1, runtime: duration.milliseconds(0))
  |> birdie.snap("json_report includes failure details")
}
