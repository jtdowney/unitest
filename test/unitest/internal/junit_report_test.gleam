import birdie
import gleam/option
import gleam/time/duration
import support
import unitest/internal/discovery
import unitest/internal/junit_report
import unitest/internal/outcome
import unitest/internal/test_failure

pub fn encode_empty_results_test() {
  junit_report.encode([], runtime: duration.milliseconds(0))
  |> birdie.snap("junit_report empty results")
}

pub fn encode_groups_by_module_and_sorts_test() {
  let results = [
    outcome.TestResult(
      item: support.test_case("wobble_test", "a_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(5),
    ),
    outcome.TestResult(
      item: support.test_case("wibble_test", "b_test"),
      outcome: outcome.Skipped,
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: support.test_case("wibble_test", "a_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(1234),
    ),
  ]

  junit_report.encode(results, runtime: duration.milliseconds(1500))
  |> birdie.snap("junit_report groups by module and sorts")
}

pub fn encode_all_failure_kinds_test() {
  let results = [
    outcome.TestResult(
      item: support.test_case("failures_test", "assert_binary_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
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
      duration: duration.milliseconds(1),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "assert_call_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        15,
        test_failure.Assert(
          message: "Assertion failed",
          span: option.None,
          kind: test_failure.FunctionCall([
            test_failure.Expression("foo"),
            test_failure.Literal("bar"),
          ]),
        ),
      ),
      duration: duration.milliseconds(1),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "assert_other_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        18,
        test_failure.Assert(
          message: "Assertion failed",
          span: option.None,
          kind: test_failure.OtherExpression,
        ),
      ),
      duration: duration.milliseconds(1),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "crashed_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        60,
        test_failure.Crashed(reason: "killed", stack: [
          test_failure.StackFrame(
            module: "failures_test",
            function: "crashed_test",
            arity: option.Some(0),
            location: test_failure.location("test/failures_test.gleam", 61),
          ),
        ]),
      ),
      duration: duration.milliseconds(5),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "generic_multiline_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        80,
        test_failure.Generic(message: "first line\nsecond line"),
      ),
      duration: duration.milliseconds(7),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "let_assert_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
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
      item: support.test_case("failures_test", "panic_no_location_test"),
      outcome: support.make_failure("", 0, test_failure.Panic(message: "boom")),
      duration: duration.milliseconds(3),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "timeout_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        50,
        test_failure.Timeout(timeout_ms: 500),
      ),
      duration: duration.milliseconds(500),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "todo_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        40,
        test_failure.Todo(message: "implement me"),
      ),
      duration: duration.milliseconds(4),
    ),
    outcome.TestResult(
      item: support.test_case("failures_test", "undef_test"),
      outcome: support.make_failure(
        "test/failures_test.gleam",
        70,
        test_failure.Undef(module: "foo", function: "bar", arity: 1),
      ),
      duration: duration.milliseconds(6),
    ),
  ]

  junit_report.encode(results, runtime: duration.milliseconds(530))
  |> birdie.snap("junit_report all failure kinds")
}

pub fn encode_escapes_xml_test() {
  let results = [
    outcome.TestResult(
      item: support.test_case("mod&<1>", "fn\"'<2>\t\n\r"),
      outcome: support.make_failure(
        "test/mod.gleam",
        12,
        test_failure.Generic(
          message: "bad & \"quoted\" <tag> 'x'\t\r\nmore <xml>",
        ),
      ),
      duration: duration.milliseconds(42),
    ),
  ]

  junit_report.encode(results, runtime: duration.milliseconds(42))
  |> birdie.snap("junit_report escapes xml")
}

pub fn encode_formats_durations_and_clamps_negative_test() {
  let results = [
    outcome.TestResult(
      item: support.test_case("durations_test", "neg_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(-10),
    ),
    outcome.TestResult(
      item: support.test_case("durations_test", "one_ms_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(5),
    ),
    outcome.TestResult(
      item: support.test_case("durations_test", "one_sec_140ms_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(1140),
    ),
    outcome.TestResult(
      item: support.test_case("durations_test", "two_digit_ms_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(42),
    ),
    outcome.TestResult(
      item: support.test_case("durations_test", "three_digit_ms_test"),
      outcome: outcome.Passed,
      duration: duration.milliseconds(500),
    ),
  ]

  junit_report.encode(results, runtime: duration.milliseconds(-5))
  |> birdie.snap("junit_report formats durations and clamps negative")
}

pub fn encode_testcase_location_test() {
  let other_file_result =
    outcome.TestResult(
      item: support.test_case("location_test", "helper_failure_test"),
      outcome: support.make_failure(
        "src/helper.gleam",
        42,
        test_failure.Generic(message: "boom"),
      ),
      duration: duration.milliseconds(1),
    )

  let fallback_result =
    outcome.TestResult(
      item: support.test_case("location_test", "fallback_test"),
      outcome: support.make_failure("", 0, test_failure.Panic(message: "boom")),
      duration: duration.milliseconds(1),
    )

  let empty_location_item =
    discovery.Test(
      module: "location_test",
      name: "empty_location_test",
      tags: [],
      file_path: "",
      line_span: discovery.LineSpan(0, 0),
    )
  let empty_location_result =
    outcome.TestResult(
      item: empty_location_item,
      outcome: outcome.Passed,
      duration: duration.milliseconds(1),
    )

  let escaped_file_item =
    discovery.Test(
      module: "location_test",
      name: "escaped_file_test",
      tags: [],
      file_path: "test/a&b\"<c>.gleam",
      line_span: discovery.LineSpan(7, 12),
    )
  let escaped_file_result =
    outcome.TestResult(
      item: escaped_file_item,
      outcome: outcome.Passed,
      duration: duration.milliseconds(1),
    )

  junit_report.encode(
    [
      other_file_result,
      fallback_result,
      empty_location_result,
      escaped_file_result,
    ],
    runtime: duration.milliseconds(4),
  )
  |> birdie.snap("junit_report testcase location attributes")
}
