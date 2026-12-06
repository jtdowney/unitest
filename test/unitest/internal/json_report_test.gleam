import gleam/dynamic/decode
import gleam/json
import gleam/option
import gleam/time/duration
import unitest/internal/discovery
import unitest/internal/json_report
import unitest/internal/outcome.{type Outcome}
import unitest/internal/test_failure

type DecodedReport {
  DecodedReport(seed: Int, runtime_ms: Int, tests: List(DecodedTest))
}

type DecodedTest {
  DecodedTest(
    module: String,
    function: String,
    duration_ms: Int,
    outcome: String,
    kind: option.Option(String),
    message: option.Option(String),
    file: option.Option(String),
    line: option.Option(Int),
  )
}

fn report_decoder() -> decode.Decoder(DecodedReport) {
  use seed <- decode.field("seed", decode.int)
  use runtime_ms <- decode.field("runtime_ms", decode.int)
  use tests <- decode.field("tests", decode.list(test_decoder()))
  decode.success(DecodedReport(seed:, runtime_ms:, tests:))
}

fn test_decoder() -> decode.Decoder(DecodedTest) {
  use module <- decode.field("module", decode.string)
  use function <- decode.field("function", decode.string)
  use duration_ms <- decode.field("duration_ms", decode.int)
  use outcome <- decode.field("outcome", decode.string)
  use kind <- decode.optional_field(
    "kind",
    option.None,
    decode.optional(decode.string),
  )
  use message <- decode.optional_field(
    "message",
    option.None,
    decode.optional(decode.string),
  )
  use file <- decode.optional_field(
    "file",
    option.None,
    decode.optional(decode.string),
  )
  use line <- decode.optional_field(
    "line",
    option.None,
    decode.optional(decode.int),
  )
  decode.success(DecodedTest(
    module:,
    function:,
    duration_ms:,
    outcome:,
    kind:,
    message:,
    file:,
    line:,
  ))
}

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
  message: String,
  file: String,
  line: Int,
  kind: test_failure.FailureKind,
) -> Outcome {
  outcome.Failed(test_failure.TestFailure(message:, file:, line:, kind:))
}

pub fn encode_empty_results_test() {
  let encoded =
    json_report.encode([], seed: 42, runtime: duration.milliseconds(0))
  assert json.parse(encoded, report_decoder())
    == Ok(DecodedReport(seed: 42, runtime_ms: 0, tests: []))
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

  let encoded =
    json_report.encode(
      results,
      seed: 1_031_209_913,
      runtime: duration.milliseconds(7),
    )
  assert json.parse(encoded, report_decoder())
    == Ok(
      DecodedReport(seed: 1_031_209_913, runtime_ms: 7, tests: [
        DecodedTest(
          module: "greeting_test",
          function: "greets_by_name_test",
          duration_ms: 3,
          outcome: "passed",
          kind: option.None,
          message: option.None,
          file: option.None,
          line: option.None,
        ),
        DecodedTest(
          module: "greeting_test",
          function: "skipped_test",
          duration_ms: 0,
          outcome: "skipped",
          kind: option.None,
          message: option.None,
          file: option.None,
          line: option.None,
        ),
      ]),
    )
}

pub fn encode_all_failure_kinds_test() {
  let results = [
    outcome.TestResult(
      item: make_test("a_test", "assert_test"),
      outcome: make_failure(
        "Assertion failed",
        "test/a_test.gleam",
        10,
        test_failure.Assert(
          start: 0,
          end: 0,
          kind: test_failure.OtherExpression,
        ),
      ),
      duration: duration.milliseconds(1),
    ),
    outcome.TestResult(
      item: make_test("a_test", "let_assert_test"),
      outcome: make_failure(
        "Let assert failed",
        "test/a_test.gleam",
        20,
        test_failure.LetAssert(start: 0, end: 0, value: "Error(Nil)"),
      ),
      duration: duration.milliseconds(2),
    ),
    outcome.TestResult(
      item: make_test("a_test", "panic_test"),
      outcome: make_failure("boom", "test/a_test.gleam", 30, test_failure.Panic),
      duration: duration.milliseconds(3),
    ),
    outcome.TestResult(
      item: make_test("a_test", "todo_test"),
      outcome: make_failure(
        "implement me",
        "test/a_test.gleam",
        40,
        test_failure.Todo,
      ),
      duration: duration.milliseconds(4),
    ),
    outcome.TestResult(
      item: make_test("a_test", "timeout_test"),
      outcome: make_failure(
        "",
        "test/a_test.gleam",
        50,
        test_failure.Timeout(timeout_ms: 500),
      ),
      duration: duration.milliseconds(500),
    ),
    outcome.TestResult(
      item: make_test("a_test", "crashed_test"),
      outcome: make_failure(
        "",
        "test/a_test.gleam",
        60,
        test_failure.Crashed(reason: "killed", stack: [
          test_failure.StackFrame(
            module: "a_test",
            function: "crashed_test",
            arity: option.Some(0),
            file: "test/a_test.gleam",
            line: 61,
          ),
        ]),
      ),
      duration: duration.milliseconds(5),
    ),
    outcome.TestResult(
      item: make_test("a_test", "undef_test"),
      outcome: make_failure(
        "",
        "test/a_test.gleam",
        70,
        test_failure.Undef(module: "foo", function: "bar", arity: 1),
      ),
      duration: duration.milliseconds(6),
    ),
    outcome.TestResult(
      item: make_test("a_test", "generic_test"),
      outcome: make_failure(
        "Test returned Error: \"bad\"\nnext\\line",
        "test\\a_test.gleam",
        80,
        test_failure.Generic,
      ),
      duration: duration.milliseconds(7),
    ),
  ]

  let encoded =
    json_report.encode(results, seed: 99, runtime: duration.milliseconds(528))
  assert json.parse(encoded, report_decoder())
    == Ok(
      DecodedReport(seed: 99, runtime_ms: 528, tests: [
        DecodedTest(
          module: "a_test",
          function: "assert_test",
          duration_ms: 1,
          outcome: "failed",
          kind: option.Some("assert"),
          message: option.Some("Assertion failed"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(10),
        ),
        DecodedTest(
          module: "a_test",
          function: "crashed_test",
          duration_ms: 5,
          outcome: "failed",
          kind: option.Some("crashed"),
          message: option.Some(
            "Process crashed: killed\n  in a_test:crashed_test/0 (test/a_test.gleam:61)",
          ),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(60),
        ),
        DecodedTest(
          module: "a_test",
          function: "generic_test",
          duration_ms: 7,
          outcome: "failed",
          kind: option.Some("generic"),
          message: option.Some("Test returned Error: \"bad\"\nnext\\line"),
          file: option.Some("test\\a_test.gleam"),
          line: option.Some(80),
        ),
        DecodedTest(
          module: "a_test",
          function: "let_assert_test",
          duration_ms: 2,
          outcome: "failed",
          kind: option.Some("let_assert"),
          message: option.Some("Let assert failed"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(20),
        ),
        DecodedTest(
          module: "a_test",
          function: "panic_test",
          duration_ms: 3,
          outcome: "failed",
          kind: option.Some("panic"),
          message: option.Some("boom"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(30),
        ),
        DecodedTest(
          module: "a_test",
          function: "timeout_test",
          duration_ms: 500,
          outcome: "failed",
          kind: option.Some("timeout"),
          message: option.Some("Test timed out after 500ms"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(50),
        ),
        DecodedTest(
          module: "a_test",
          function: "todo_test",
          duration_ms: 4,
          outcome: "failed",
          kind: option.Some("todo"),
          message: option.Some("implement me"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(40),
        ),
        DecodedTest(
          module: "a_test",
          function: "undef_test",
          duration_ms: 6,
          outcome: "failed",
          kind: option.Some("undef"),
          message: option.Some("Undefined function: foo:bar/1"),
          file: option.Some("test/a_test.gleam"),
          line: option.Some(70),
        ),
      ]),
    )
}

fn names_and_details_decoder() -> decode.Decoder(
  List(#(String, String, option.Option(String))),
) {
  use tests <- decode.field(
    "tests",
    decode.list({
      use module <- decode.field("module", decode.string)
      use function <- decode.field("function", decode.string)
      use details <- decode.optional_field(
        "details",
        option.None,
        decode.optional(decode.string),
      )
      decode.success(#(module, function, details))
    }),
  )
  decode.success(tests)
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

  let encoded =
    json_report.encode(results, seed: 1, runtime: duration.milliseconds(0))
  assert json.parse(encoded, names_and_details_decoder())
    == Ok([
      #("wibble_test", "a_test", option.None),
      #("wibble_test", "b_test", option.None),
      #("wobble_test", "a_test", option.None),
    ])
}

pub fn encode_includes_failure_details_test() {
  let results = [
    outcome.TestResult(
      item: make_test("wibble_test", "binary_assert_test"),
      outcome: make_failure(
        "Assertion failed",
        "test/wibble_test.gleam",
        10,
        test_failure.Assert(
          start: 0,
          end: 0,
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
        "Let assert failed",
        "test/wibble_test.gleam",
        20,
        test_failure.LetAssert(start: 0, end: 0, value: "Error(Nil)"),
      ),
      duration: duration.milliseconds(0),
    ),
    outcome.TestResult(
      item: make_test("wibble_test", "panic_test"),
      outcome: make_failure(
        "wobble",
        "test/wibble_test.gleam",
        30,
        test_failure.Panic,
      ),
      duration: duration.milliseconds(0),
    ),
  ]

  let encoded =
    json_report.encode(results, seed: 1, runtime: duration.milliseconds(0))
  assert json.parse(encoded, names_and_details_decoder())
    == Ok([
      #(
        "wibble_test",
        "binary_assert_test",
        option.Some("left:  2\nright: 3\noperator: =="),
      ),
      #("wibble_test", "let_assert_test", option.Some("value: Error(Nil)")),
      #("wibble_test", "panic_test", option.None),
    ])
}
