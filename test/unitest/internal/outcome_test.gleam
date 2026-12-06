import gleam/dynamic.{type Dynamic}
import gleam/option
import unitest/internal/outcome
import unitest/internal/test_failure

fn prop(key: String, value: Dynamic) -> #(Dynamic, Dynamic) {
  #(dynamic.string(key), value)
}

fn make_asserted_expr(kind: String, value: String) -> Dynamic {
  dynamic.properties([
    prop("kind", dynamic.string(kind)),
    prop("value", dynamic.string(value)),
  ])
}

pub fn from_dynamic_decodes_basic_kinds_test() {
  assert outcome.from_dynamic(
      dynamic.properties([prop("kind", dynamic.string("ran"))]),
    )
    == outcome.Passed

  assert outcome.from_dynamic(
      dynamic.properties([prop("kind", dynamic.string("skip"))]),
    )
    == outcome.Skipped

  assert outcome.from_dynamic(
      dynamic.properties([prop("kind", dynamic.string("wat"))]),
    )
    == outcome.generic_failure("Unknown result kind")

  assert outcome.from_dynamic(dynamic.int(42))
    == outcome.generic_failure("Failed to decode test result")
}

pub fn from_gleam_error_decodes_assert_binary_operator_test() {
  let raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("assert")),
      prop("message", dynamic.string("Assertion failed")),
      prop("file", dynamic.string("test/a.gleam")),
      prop("line", dynamic.int(12)),
      prop("start", dynamic.int(10)),
      prop("end", dynamic.int(25)),
      prop("kind", dynamic.string("binary_operator")),
      prop("operator", dynamic.string("==")),
      prop("left", make_asserted_expr("literal", "1")),
      prop("right", make_asserted_expr("expression", "2")),
    ])

  assert outcome.from_gleam_error(raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/a.gleam", 12),
      kind: test_failure.Assert(
        message: "Assertion failed",
        span: test_failure.byte_span(10, 25),
        kind: test_failure.BinaryOperator(
          operator: "==",
          left: test_failure.Literal("1"),
          right: test_failure.Expression("2"),
        ),
      ),
    ))
}

pub fn from_gleam_error_decodes_assert_function_call_and_other_test() {
  let fn_call_raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("assert")),
      prop("file", dynamic.string("test/a.gleam")),
      prop("line", dynamic.int(5)),
      prop("start", dynamic.int(1)),
      prop("end", dynamic.int(20)),
      prop("kind", dynamic.string("function_call")),
      prop(
        "arguments",
        dynamic.list([
          make_asserted_expr("literal", "\"hello\""),
          dynamic.properties([prop("kind", dynamic.string("unevaluated"))]),
        ]),
      ),
    ])
  assert outcome.from_gleam_error(fn_call_raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/a.gleam", 5),
      kind: test_failure.Assert(
        message: "Assertion failed",
        span: test_failure.byte_span(1, 20),
        kind: test_failure.FunctionCall([
          test_failure.Literal("\"hello\""),
          test_failure.Unevaluated,
        ]),
      ),
    ))

  let other_raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("assert")),
      prop("message", dynamic.string("other expr")),
      prop("file", dynamic.string("test/a.gleam")),
      prop("line", dynamic.int(8)),
      prop("start", dynamic.int(2)),
      prop("end", dynamic.int(15)),
    ])
  assert outcome.from_gleam_error(other_raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/a.gleam", 8),
      kind: test_failure.Assert(
        message: "other expr",
        span: test_failure.byte_span(2, 15),
        kind: test_failure.OtherExpression,
      ),
    ))
}

pub fn from_gleam_error_decodes_let_assert_panic_and_todo_test() {
  let let_assert_raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("let_assert")),
      prop("file", dynamic.string("test/b.gleam")),
      prop("line", dynamic.int(7)),
      prop("start", dynamic.int(3)),
      prop("end", dynamic.int(18)),
      prop("value", dynamic.string("Error(Nil)")),
    ])
  assert outcome.from_gleam_error(let_assert_raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/b.gleam", 7),
      kind: test_failure.LetAssert(
        message: "Let assert failed",
        span: test_failure.byte_span(3, 18),
        value: "Error(Nil)",
      ),
    ))

  let panic_raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("panic")),
      prop("message", dynamic.string("boom")),
      prop("file", dynamic.string("test/b.gleam")),
      prop("line", dynamic.int(9)),
    ])
  assert outcome.from_gleam_error(panic_raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/b.gleam", 9),
      kind: test_failure.Panic(message: "boom"),
    ))

  let todo_raw =
    dynamic.properties([
      prop("gleam_error", dynamic.string("todo")),
      prop("file", dynamic.string("test/b.gleam")),
      prop("line", dynamic.int(11)),
    ])
  assert outcome.from_gleam_error(todo_raw)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/b.gleam", 11),
      kind: test_failure.Todo(message: "Panic"),
    ))
}

pub fn decode_direct_worker_outcomes_test() {
  let err_ret =
    dynamic.properties([
      prop("kind", dynamic.string("error_return")),
      prop("reason", dynamic.string("\"bad\"")),
    ])
  assert outcome.from_dynamic(err_ret) == outcome.error_return("\"bad\"")

  let undef_raw =
    dynamic.properties([
      prop("kind", dynamic.string("undef")),
      prop("module", dynamic.string("mod")),
      prop("function", dynamic.string("fn_test")),
      prop("arity", dynamic.int(0)),
    ])
  assert outcome.from_dynamic(undef_raw)
    == outcome.undef(module: "mod", function: "fn_test", arity: 0)

  let gleam_err_wrapped =
    dynamic.properties([
      prop("kind", dynamic.string("gleam_error")),
      prop(
        "error",
        dynamic.properties([
          prop("gleam_error", dynamic.string("panic")),
          prop("message", dynamic.string("oops")),
          prop("file", dynamic.string("test/c.gleam")),
          prop("line", dynamic.int(4)),
        ]),
      ),
    ])
  assert outcome.from_dynamic(gleam_err_wrapped)
    == outcome.Failed(test_failure.TestFailure(
      location: test_failure.location("test/c.gleam", 4),
      kind: test_failure.Panic(message: "oops"),
    ))
}

pub fn translate_js_error_handles_node_and_runtime_errors_test() {
  assert outcome.translate_js_error(
      code: "ERR_PACKAGE_PATH_NOT_EXPORTED",
      name: "Error",
      message: "Package subpath './foo' does not provide an export named 'missing_fn'",
    )
    == Ok("Undefined function: missing_fn")

  assert outcome.translate_js_error(
      code: "ERR_MODULE_NOT_FOUND",
      name: "Error",
      message: "Cannot find module '/tmp/missing.mjs' imported from /tmp/a.mjs",
    )
    == Ok("Module not found: /tmp/missing.mjs")

  assert outcome.translate_js_error(
      code: "",
      name: "TypeError",
      message: "mod.not_a_fn is not a function",
    )
    == Ok("Undefined function: not_a_fn (mod.not_a_fn is not a function)")

  assert outcome.translate_js_error(
      code: "",
      name: "TypeError",
      message: "mod.delete$ is not a function",
    )
    == Ok("Undefined function: delete$ (mod.delete$ is not a function)")

  assert outcome.translate_js_error(
      code: "",
      name: "TypeError",
      message: "Foo$Bar is not a function",
    )
    == Ok("Undefined function: Foo$Bar")

  assert outcome.translate_js_error(
      code: "",
      name: "ReferenceError",
      message: "missingVar is not defined",
    )
    == Ok("Undefined: missingVar")

  assert outcome.translate_js_error(
      code: "",
      name: "Error",
      message: "something exploded",
    )
    == Error(Nil)
}

pub fn parse_js_stack_extracts_frames_test() {
  let stack =
    "Error: boom\n"
    <> "    at async Object.run_it (file:///Users/me/proj/build/dev/javascript/pkg/my_mod.mjs:42:9)\n"
    <> "    at file:///Users/me/proj/test/runner.mjs:15:3\n"
    <> "    at new Widget (file:///C:/Users/me/proj/widget.mjs:18:5)\n"
    <> "    at new CjsWidget (C:\\Users\\me\\proj\\cjs_widget.cjs:22:7)\n"
    <> "    at invalid line"

  assert outcome.parse_js_stack(stack)
    == [
      test_failure.StackFrame(
        module: "my_mod",
        function: "run_it",
        arity: option.None,
        location: test_failure.location(
          "/Users/me/proj/build/dev/javascript/pkg/my_mod.mjs",
          42,
        ),
      ),
      test_failure.StackFrame(
        module: "runner",
        function: "<anonymous>",
        arity: option.None,
        location: test_failure.location("/Users/me/proj/test/runner.mjs", 15),
      ),
      test_failure.StackFrame(
        module: "widget",
        function: "Widget",
        arity: option.None,
        location: test_failure.location("C:/Users/me/proj/widget.mjs", 18),
      ),
      test_failure.StackFrame(
        module: "cjs_widget",
        function: "CjsWidget",
        arity: option.None,
        location: test_failure.location(
          "C:\\Users\\me\\proj\\cjs_widget.cjs",
          22,
        ),
      ),
    ]
}

pub fn decode_js_error_translates_or_builds_crashed_stack_test() {
  let nullish_raw =
    dynamic.properties([
      prop("kind", dynamic.string("js_error")),
      prop("is_nullish", dynamic.bool(True)),
      prop("message", dynamic.string("undefined")),
    ])
  assert outcome.from_dynamic(nullish_raw)
    == outcome.generic_failure("Test threw undefined")

  let type_err_raw =
    dynamic.properties([
      prop("kind", dynamic.string("js_error")),
      prop("name", dynamic.string("TypeError")),
      prop("message", dynamic.string("foo is not a function")),
    ])
  assert outcome.from_dynamic(type_err_raw)
    == outcome.generic_failure("Undefined function: foo")

  let type_err_with_stack_raw =
    dynamic.properties([
      prop("kind", dynamic.string("js_error")),
      prop("name", dynamic.string("TypeError")),
      prop("message", dynamic.string("obj.wibble is not a function")),
      prop(
        "stack",
        dynamic.string(
          "TypeError: obj.wibble is not a function\n    at wobble (file:///app/test/wibble.mjs:3:7)",
        ),
      ),
    ])
  assert outcome.from_dynamic(type_err_with_stack_raw)
    == outcome.crashed(
      "Undefined function: wibble (obj.wibble is not a function)",
      [
        test_failure.StackFrame(
          module: "wibble",
          function: "wobble",
          arity: option.None,
          location: test_failure.location("/app/test/wibble.mjs", 3),
        ),
      ],
    )

  let module_not_found_raw =
    dynamic.properties([
      prop("kind", dynamic.string("js_error")),
      prop("code", dynamic.string("ERR_MODULE_NOT_FOUND")),
      prop("name", dynamic.string("Error")),
      prop("message", dynamic.string("Cannot find module '/app/wibble.mjs'")),
      prop(
        "stack",
        dynamic.string(
          "Error: Cannot find module\n    at resolve (node:internal/modules/esm/resolve:1:1)",
        ),
      ),
    ])
  assert outcome.from_dynamic(module_not_found_raw)
    == outcome.generic_failure("Module not found: /app/wibble.mjs")

  let crash_raw =
    dynamic.properties([
      prop("kind", dynamic.string("js_error")),
      prop("name", dynamic.string("Error")),
      prop("message", dynamic.string("kaboom")),
      prop(
        "stack",
        dynamic.string(
          "Error: kaboom\n    at boom (file:///app/test/wibble.mjs:9:2)",
        ),
      ),
    ])
  assert outcome.from_dynamic(crash_raw)
    == outcome.crashed("kaboom", [
      test_failure.StackFrame(
        module: "wibble",
        function: "boom",
        arity: option.None,
        location: test_failure.location("/app/test/wibble.mjs", 9),
      ),
    ])
}
