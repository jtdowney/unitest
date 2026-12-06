import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import gleam/time/duration.{type Duration}
import simplifile
import unitest/internal/format

pub type SourceLocation {
  SourceLocation(file: String, line: Int)
}

pub type ByteSpan {
  ByteSpan(start: Int, end: Int)
}

pub fn location(file: String, line: Int) -> Option(SourceLocation) {
  case file, line > 0 {
    "", _ | _, False -> option.None
    _, True -> option.Some(SourceLocation(file:, line:))
  }
}

pub fn byte_span(start: Int, end: Int) -> Option(ByteSpan) {
  case start > 0 && end > start {
    True -> option.Some(ByteSpan(start:, end:))
    False -> option.None
  }
}

pub type TestFailure {
  TestFailure(location: Option(SourceLocation), kind: FailureKind)
}

pub type FailureKind {
  Assert(message: String, span: Option(ByteSpan), kind: AssertKind)
  Panic(message: String)
  Todo(message: String)
  LetAssert(message: String, span: Option(ByteSpan), value: String)
  Timeout(timeout_ms: Int)
  Crashed(reason: String, stack: List(StackFrame))
  Undef(module: String, function: String, arity: Int)
  Generic(message: String)
}

pub type StackFrame {
  StackFrame(
    module: String,
    function: String,
    arity: Option(Int),
    location: Option(SourceLocation),
  )
}

pub type AssertKind {
  BinaryOperator(operator: String, left: ExprKind, right: ExprKind)
  FunctionCall(arguments: List(ExprKind))
  OtherExpression
}

pub type ExprKind {
  Literal(value: String)
  Expression(value: String)
  Unevaluated
}

/// Drop frames inside unitest's own runner/FFI so crash traces show user code.
pub fn drop_internal_frames(stack: List(StackFrame)) -> List(StackFrame) {
  list.filter(stack, fn(frame) {
    let internal_file = case frame.location {
      option.Some(SourceLocation(file:, ..)) -> {
        let normalized = string.replace(file, "\\", "/")
        string.contains(normalized, "/javascript/unitest/")
        || string.starts_with(normalized, "node:")
      }
      option.None -> False
    }
    !{
      frame.module == "unitest"
      || string.starts_with(frame.module, "unitest@")
      || frame.module == "unitest_ffi"
      || frame.module == "unitest_worker_ffi"
      || internal_file
    }
  })
}

pub fn extract_snippet(file: String, span: ByteSpan) -> Result(String, Nil) {
  use <- bool.guard(
    when: span.start <= 0 || span.end <= span.start,
    return: Error(Nil),
  )
  let length = span.end - span.start

  use content <- result.try(
    simplifile.read_bits(file) |> result.replace_error(Nil),
  )
  use snippet_bits <- result.try(bit_array.slice(content, span.start, length))
  bit_array.to_string(snippet_bits)
  |> result.replace_error(Nil)
  |> result.map(string.trim)
}

pub fn format_failure(
  index index: Int,
  module module: String,
  name name: String,
  duration duration: Duration,
  error error: TestFailure,
  source source: Option(String),
  use_color use_color: Bool,
) -> String {
  let header =
    format.maybe_color(
      int.to_string(index)
        <> ") "
        <> module
        <> "."
        <> name
        <> " ("
        <> format.duration(duration)
        <> ")",
      use_color,
      format.red,
    )
  let location = case error.location {
    option.None -> ""
    option.Some(SourceLocation(file:, line:)) ->
      format.maybe_color(
        "   " <> file <> ":" <> int.to_string(line),
        use_color,
        format.dim,
      )
  }
  let snippet = case source {
    option.None -> ""
    option.Some(code) ->
      format.maybe_color("\n     " <> code, use_color, format.cyan)
  }
  let values = case error.kind, source {
    Assert(kind: BinaryOperator(left:, right:, ..), ..), option.Some(_) ->
      format_labeled_operands(left, right, use_color)
    _, _ -> format_values(error.kind, use_color)
  }
  let message = case message_text(error) {
    "" -> ""
    msg -> format.maybe_color("   " <> msg, use_color, format.red)
  }

  format.join_present([header, location, snippet, values, message], "\n")
}

fn format_values(kind: FailureKind, use_color: Bool) -> String {
  case kind {
    Assert(kind: assert_kind, ..) ->
      format_assert_values(assert_kind, use_color)
    LetAssert(value: "", ..) -> ""
    LetAssert(value: v, ..) ->
      format.maybe_color("\n   value: " <> v, use_color, format.yellow)
    Panic(..)
    | Todo(..)
    | Generic(..)
    | Timeout(..)
    | Crashed(..)
    | Undef(..) -> ""
  }
}

pub fn details_text(kind: FailureKind) -> String {
  format_values(kind, False)
  |> string.split("\n")
  |> list.map(string.trim)
  |> format.join_present("\n")
}

pub fn kind_name(kind: FailureKind) -> String {
  case kind {
    Assert(..) -> "assert"
    LetAssert(..) -> "let_assert"
    Panic(..) -> "panic"
    Todo(..) -> "todo"
    Timeout(..) -> "timeout"
    Crashed(..) -> "crashed"
    Undef(..) -> "undef"
    Generic(..) -> "generic"
  }
}

pub fn message_text(failure: TestFailure) -> String {
  case failure.kind {
    Timeout(timeout_ms:) ->
      "Test timed out after " <> int.to_string(timeout_ms) <> "ms"
    Crashed(reason:, stack:) ->
      "Process crashed: " <> reason <> stack_suffix(stack)
    Undef(module:, function:, arity:) ->
      "Undefined function: "
      <> module
      <> ":"
      <> function
      <> "/"
      <> int.to_string(arity)
    Assert(message:, ..)
    | Panic(message:)
    | Todo(message:)
    | LetAssert(message:, ..)
    | Generic(message:) -> message
  }
}

fn stack_suffix(stack: List(StackFrame)) -> String {
  stack
  |> drop_internal_frames
  |> list.map(frame_line)
  |> string.concat
}

fn frame_line(frame: StackFrame) -> String {
  let arity_suffix = case frame.arity {
    option.Some(arity) -> "/" <> int.to_string(arity)
    option.None -> ""
  }
  let location = case frame.location {
    option.None -> ""
    option.Some(SourceLocation(file:, line:)) ->
      " (" <> file <> ":" <> int.to_string(line) <> ")"
  }
  "\n  in " <> frame.module <> ":" <> frame.function <> arity_suffix <> location
}

fn format_assert_values(kind: AssertKind, use_color: Bool) -> String {
  case kind {
    BinaryOperator(operator:, left:, right:) ->
      case format_expr_value(left), format_expr_value(right) {
        "", "" -> ""
        left_value, right_value ->
          format.maybe_color(
            "\n   left:  "
              <> left_value
              <> "\n   right: "
              <> right_value
              <> "\n   operator: "
              <> operator,
            use_color,
            format.yellow,
          )
      }
    FunctionCall(arguments:) -> {
      let args =
        list.index_map(arguments, fn(arg, index) {
          case format_expr_value(arg) {
            "" -> ""
            v -> "   arg " <> int.to_string(index) <> ": " <> v
          }
        })
      case format.join_present(args, "\n") {
        "" -> ""
        text -> format.maybe_color("\n" <> text, use_color, format.yellow)
      }
    }
    OtherExpression -> ""
  }
}

fn format_expr_value(kind: ExprKind) -> String {
  case kind {
    Literal(value:) | Expression(value:) -> value
    Unevaluated -> ""
  }
}

fn format_labeled_operands(
  left: ExprKind,
  right: ExprKind,
  use_color: Bool,
) -> String {
  case format_expr_value(left), format_expr_value(right) {
    "", "" -> ""
    left_value, right_value ->
      format.maybe_color(
        "\n   left:  "
          <> left_value
          <> expr_kind_label(left)
          <> "\n   right: "
          <> right_value
          <> expr_kind_label(right),
        use_color,
        format.yellow,
      )
  }
}

fn expr_kind_label(kind: ExprKind) -> String {
  case kind {
    Literal(_) -> " (literal)"
    Expression(_) -> " (expression)"
    Unevaluated -> ""
  }
}
