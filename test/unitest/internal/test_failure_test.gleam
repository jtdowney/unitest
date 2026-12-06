import birdie
import gleam/option
import gleam/time/duration
import simplifile
import support
import unitest/internal/test_failure.{type TestFailure}

fn binary_operator_failure(
  message message: String,
  left left: test_failure.ExprKind,
  right right: test_failure.ExprKind,
) -> TestFailure {
  test_failure.TestFailure(
    location: option.None,
    kind: test_failure.Assert(
      message:,
      span: option.None,
      kind: test_failure.BinaryOperator(operator: "==", left:, right:),
    ),
  )
}

fn frame(module: String, file: String) -> test_failure.StackFrame {
  test_failure.StackFrame(
    module:,
    function: "f",
    arity: option.Some(0),
    location: test_failure.location(file, 1),
  )
}

fn with_snippet_file(run: fn(String) -> a) -> a {
  use path <- support.with_temp_file()
  let assert Ok(Nil) =
    simplifile.write(
      path,
      "hello   world
",
    )
  run(path)
}

pub fn drop_internal_frames_keeps_user_drops_unitest_test() {
  let my_mod = frame("my_mod", "src/my_mod.gleam")
  let helpers = frame("my_unitest_helpers", "src/my_unitest_helpers.gleam")
  let utils = frame("unitest_utils", "src/unitest_unitest.gleam")

  let input = [
    my_mod,
    frame("unitest", "src/unitest.gleam"),
    helpers,
    frame("unitest@internal@runner", "src/unitest/internal/unitest.gleam"),
    utils,
    frame("unitest_ffi", "src/unitest_ffi.erl"),
    frame(
      "runner",
      "/app/build/dev/javascript/unitest/unitest@internal@unitest.mjs",
    ),
    frame("task_queues", "node:internal/process/task_queues"),
    frame("unitest_worker_ffi", ""),
    frame(
      "pool",
      "C:\\app\\build\\dev\\javascript\\unitest\\unitest\\internal\\pool.mjs",
    ),
  ]

  assert test_failure.drop_internal_frames(input) == [my_mod, helpers, utils]
}

pub fn extract_snippet_extracts_content_from_file_test() {
  use path <- with_snippet_file
  assert test_failure.extract_snippet(path, test_failure.ByteSpan(8, 13))
    == Ok("world")
}

pub fn extract_snippet_returns_error_test() {
  assert test_failure.extract_snippet(
      "any_file.gleam",
      test_failure.ByteSpan(10, 5),
    )
    == Error(Nil)
  assert test_failure.byte_span(10, 5) == option.None
  assert test_failure.extract_snippet(
      "any_file.gleam",
      test_failure.ByteSpan(0, 10),
    )
    == Error(Nil)
  assert test_failure.byte_span(0, 10) == option.None
  assert test_failure.extract_snippet(
      "nonexistent_file_12345.gleam",
      test_failure.ByteSpan(1, 10),
    )
    == Error(Nil)
}

pub fn extract_snippet_trims_whitespace_test() {
  use path <- with_snippet_file
  assert test_failure.extract_snippet(path, test_failure.ByteSpan(5, 13))
    == Ok("world")
}

pub fn format_failure_generic_test() {
  let failure = support.generic_failure("Assertion failed: expected True")
  test_failure.format_failure(
    index: 1,
    module: "math_test",
    name: "addition_test",
    duration: duration.milliseconds(42),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure generic with header and message")
}

pub fn format_failure_includes_location_test() {
  let failure =
    test_failure.TestFailure(
      ..support.generic_failure("failed"),
      location: test_failure.location("test/foo_test.gleam", 25),
    )
  test_failure.format_failure(
    index: 1,
    module: "foo_test",
    name: "checks_location_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with location")
}

pub fn format_failure_includes_source_snippet_test() {
  let failure = support.generic_failure("failed")
  test_failure.format_failure(
    index: 1,
    module: "math_test",
    name: "checks_value_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.Some("assert x == 5"),
    use_color: False,
  )
  |> birdie.snap("format_failure with source snippet")
}

pub fn format_failure_labels_expression_values_test() {
  let failure =
    binary_operator_failure(
      message: "",
      left: test_failure.Expression("5"),
      right: test_failure.Literal("6"),
    )

  test_failure.format_failure(
    index: 1,
    module: "math_test",
    name: "compares_expression_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.Some("assert x == 6"),
    use_color: False,
  )
  |> birdie.snap("format_failure labels expression and literal values")
}

pub fn format_failure_labels_literal_values_test() {
  let failure =
    binary_operator_failure(
      message: "",
      left: test_failure.Literal("5"),
      right: test_failure.Literal("6"),
    )

  test_failure.format_failure(
    index: 1,
    module: "math_test",
    name: "compares_literals_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.Some("assert 5 == 6"),
    use_color: False,
  )
  |> birdie.snap("format_failure labels literal values")
}

pub fn format_failure_omits_location_when_file_empty_test() {
  let failure =
    test_failure.TestFailure(
      ..support.generic_failure("err"),
      location: test_failure.location("", 10),
    )
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "missing_file_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure omits location when file empty")
}

pub fn format_failure_omits_location_when_line_zero_test() {
  let failure =
    test_failure.TestFailure(
      ..support.generic_failure("err"),
      location: test_failure.location("test.gleam", 0),
    )
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "missing_line_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure omits location when line zero")
}

pub fn format_failure_with_binary_operator_test() {
  let failure =
    binary_operator_failure(
      message: "Assertion failed",
      left: test_failure.Expression("5"),
      right: test_failure.Literal("6"),
    )

  test_failure.format_failure(
    index: 1,
    module: "math_test",
    name: "equality_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with binary operator")
}

pub fn format_failure_with_color_test() {
  let failure = support.generic_failure("failed")
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "colored_failure_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: True,
  )
  |> birdie.snap("format_failure with color includes ansi codes")
}

pub fn format_failure_with_crashed_reason_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Crashed("killed", []),
    )
  test_failure.format_failure(
    index: 1,
    module: "worker_test",
    name: "crashes_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with crashed reason")
}

pub fn format_failure_with_crashed_stack_frames_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Crashed("badmatch", [
        test_failure.StackFrame(
          module: "my_mod",
          function: "run",
          arity: option.Some(1),
          location: test_failure.location("src/my_mod.gleam", 12),
        ),
        test_failure.StackFrame(
          module: "my_mod",
          function: "call",
          arity: option.Some(0),
          location: test_failure.location("src/my_mod.gleam", 5),
        ),
      ]),
    )
  test_failure.format_failure(
    index: 1,
    module: "worker_test",
    name: "crashes_with_stack_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with crashed stack frames")
}

pub fn format_failure_omits_unknown_frame_arity_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Crashed("boom", [
        test_failure.StackFrame(
          module: "app",
          function: "run",
          arity: option.None,
          location: test_failure.location("src/app.mjs", 10),
        ),
      ]),
    )
  test_failure.format_failure(
    index: 1,
    module: "worker_test",
    name: "js_crash_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure omits unknown frame arity")
}

pub fn format_failure_with_function_call_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Assert(
        message: "Assertion failed",
        span: option.None,
        kind: test_failure.FunctionCall(arguments: [
          test_failure.Expression("\"hello\""),
          test_failure.Literal("5"),
        ]),
      ),
    )

  test_failure.format_failure(
    index: 1,
    module: "string_test",
    name: "checks_length_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with function call args")
}

pub fn format_failure_skips_unevaluated_function_call_args_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Assert(
        message: "Assertion failed",
        span: option.None,
        kind: test_failure.FunctionCall(arguments: [
          test_failure.Expression("\"hello\""),
          test_failure.Unevaluated,
          test_failure.Literal("5"),
        ]),
      ),
    )

  test_failure.format_failure(
    index: 1,
    module: "string_test",
    name: "skips_unevaluated_arg_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure skips unevaluated function call args")
}

pub fn format_failure_with_let_assert_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.LetAssert(
        message: "Pattern match failed",
        span: option.None,
        value: "Error(Nil)",
      ),
    )

  test_failure.format_failure(
    index: 1,
    module: "parser_test",
    name: "parses_input_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with let assert value")
}

pub fn format_failure_with_panic_test() {
  let failure =
    test_failure.TestFailure(
      location: test_failure.location("test.gleam", 5),
      kind: test_failure.Panic(message: "explicit panic"),
    )
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "panics_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with panic")
}

pub fn format_failure_with_timeout_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Timeout(5000),
    )
  test_failure.format_failure(
    index: 1,
    module: "worker_test",
    name: "times_out_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with timeout")
}

pub fn format_failure_with_todo_test() {
  let failure =
    test_failure.TestFailure(
      location: test_failure.location("test.gleam", 10),
      kind: test_failure.Todo(message: "not implemented yet"),
    )
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "todo_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with todo")
}

pub fn format_failure_with_undef_test() {
  let failure =
    test_failure.TestFailure(
      location: option.None,
      kind: test_failure.Undef(module: "my_mod", function: "missing", arity: 2),
    )
  test_failure.format_failure(
    index: 1,
    module: "example_test",
    name: "calls_missing_function_test",
    duration: duration.milliseconds(0),
    error: failure,
    source: option.None,
    use_color: False,
  )
  |> birdie.snap("format_failure with undef")
}
