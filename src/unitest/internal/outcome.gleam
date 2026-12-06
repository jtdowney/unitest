import gleam/bool
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode
import gleam/int
import gleam/list
import gleam/option
import gleam/result
import gleam/string
import gleam/time/duration.{type Duration}
import unitest/internal/discovery
import unitest/internal/test_failure.{type TestFailure}

pub type Outcome {
  Passed
  Failed(reason: TestFailure)
  Skipped
}

pub type TestResult {
  TestResult(item: discovery.Test, outcome: Outcome, duration: Duration)
}

fn unlocated_failure(kind: test_failure.FailureKind) -> Outcome {
  Failed(test_failure.TestFailure(location: option.None, kind:))
}

pub fn generic_failure(message: String) -> Outcome {
  unlocated_failure(test_failure.Generic(message:))
}

pub fn error_return(inspected_reason: String) -> Outcome {
  generic_failure("Test returned Error: " <> inspected_reason)
}

pub fn timeout(timeout_ms: Int) -> Outcome {
  unlocated_failure(test_failure.Timeout(timeout_ms:))
}

pub fn crashed(
  reason: String,
  stack: List(test_failure.StackFrame),
) -> Outcome {
  unlocated_failure(test_failure.Crashed(reason:, stack:))
}

pub fn undef(
  module module: String,
  function function: String,
  arity arity: Int,
) -> Outcome {
  unlocated_failure(test_failure.Undef(module:, function:, arity:))
}

pub fn stack_frame(
  module module: String,
  function function: String,
  arity arity: Int,
  file file: String,
  line line: Int,
) -> test_failure.StackFrame {
  test_failure.StackFrame(
    module:,
    function:,
    arity: option.Some(arity),
    location: test_failure.location(file, line),
  )
}

pub fn from_gleam_error(raw: Dynamic) -> Outcome {
  case decode.run(raw, gleam_error_decoder()) {
    Ok(result) -> result
    Error(_) -> generic_failure("Failed to decode Gleam error")
  }
}

pub fn from_dynamic(raw: Dynamic) -> Outcome {
  let decoder = {
    use tag <- decode.field("kind", decode.string)
    case tag {
      "ran" -> decode.success(Passed)
      "skip" -> decode.success(Skipped)
      "gleam_error" -> {
        use err <- decode.field("error", gleam_error_decoder())
        decode.success(err)
      }
      "error_return" -> {
        use reason <- decode.optional_field("reason", "", decode.string)
        decode.success(error_return(reason))
      }
      "undef" -> {
        use module <- decode.optional_field("module", "", decode.string)
        use function <- decode.optional_field("function", "", decode.string)
        use arity <- decode.optional_field("arity", 0, decode.int)
        decode.success(undef(module:, function:, arity:))
      }
      "js_error" -> decode_js_error()
      _ -> decode.success(generic_failure("Unknown result kind"))
    }
  }

  case decode.run(raw, decoder) {
    Ok(result) -> result
    Error(_) -> generic_failure("Failed to decode test result")
  }
}

fn decode_js_error() -> decode.Decoder(Outcome) {
  use is_nullish <- decode.optional_field("is_nullish", False, decode.bool)
  use code <- decode.optional_field("code", "", decode.string)
  use name <- decode.optional_field("name", "", decode.string)
  use message <- decode.optional_field("message", "", decode.string)
  use <- bool.guard(
    when: is_nullish,
    return: decode.success(generic_failure("Test threw " <> message)),
  )

  use stack <- decode.optional_field("stack", "", decode.string)
  let frames = parse_js_stack(stack)
  case
    translate_js_error(code:, name:, message:),
    test_failure.drop_internal_frames(frames)
  {
    Ok(translated), [] -> decode.success(generic_failure(translated))
    Ok(translated), _ -> decode.success(crashed(translated, frames))
    Error(Nil), _ -> decode.success(crashed(message, frames))
  }
}

pub fn translate_js_error(
  code code: String,
  name name: String,
  message message: String,
) -> Result(String, Nil) {
  case code, name {
    "ERR_PACKAGE_PATH_NOT_EXPORTED", _ ->
      extract_quoted_after(message, "does not provide an export named ")
      |> result.map(fn(exported) { "Undefined function: " <> exported })
      |> result.lazy_or(fn() { translate_cannot_find_module(message) })
    "ERR_MODULE_NOT_FOUND", _ | "MODULE_NOT_FOUND", _ ->
      translate_cannot_find_module(message)
    _, "TypeError" ->
      extract_identifier_before(message, " is not a function")
      |> result.map(fn(ident) {
        case string.contains(message, "." <> ident <> " is not a function") {
          True -> "Undefined function: " <> ident <> " (" <> message <> ")"
          False -> "Undefined function: " <> ident
        }
      })
    _, "ReferenceError" ->
      extract_identifier_before(message, " is not defined")
      |> result.map(fn(ident) { "Undefined: " <> ident })
    _, _ -> Error(Nil)
  }
}

fn translate_cannot_find_module(message: String) -> Result(String, Nil) {
  case extract_quoted_after(message, "Cannot find module ") {
    Ok(mod) -> Ok("Module not found: " <> mod)
    Error(Nil) -> Ok(message)
  }
}

fn extract_quoted_after(text: String, marker: String) -> Result(String, Nil) {
  use #(_, after) <- result.try(string.split_once(text, marker))
  case after {
    "'" <> rest -> string.split_once(rest, "'") |> result.map(fn(p) { p.0 })
    "\"" <> rest -> string.split_once(rest, "\"") |> result.map(fn(p) { p.0 })
    _ -> Error(Nil)
  }
}

fn extract_identifier_before(
  text: String,
  marker: String,
) -> Result(String, Nil) {
  use #(before, _) <- result.try(string.split_once(text, marker))
  let ident =
    before
    |> string.to_graphemes
    |> list.reverse
    |> list.take_while(is_word_char)
    |> list.reverse
    |> string.concat
  use <- bool.guard(when: ident == "", return: Error(Nil))
  Ok(ident)
}

fn is_word_char(ch: String) -> Bool {
  ch == "_"
  || ch == "$"
  || string.contains(
    "abcdefghijklmnopqrstuvwxyz0123456789",
    string.lowercase(ch),
  )
}

pub fn parse_js_stack(stack: String) -> List(test_failure.StackFrame) {
  stack
  |> string.split("\n")
  |> list.filter_map(parse_js_stack_line)
}

fn parse_js_stack_line(line: String) -> Result(test_failure.StackFrame, Nil) {
  case string.trim(line) {
    "at " <> rest -> {
      let #(function_name, location) = split_frame_location(rest)
      use #(raw_file, line_num) <- result.try(split_location_line_col(location))
      let file = strip_file_url(raw_file)
      let module = strip_extension(path_basename(file))
      let function = extract_function_name(function_name)
      Ok(test_failure.StackFrame(
        module:,
        function:,
        arity: option.None,
        location: test_failure.location(file, line_num),
      ))
    }
    _ -> Error(Nil)
  }
}

fn strip_file_url(raw_file: String) -> String {
  case raw_file {
    "file:///" <> rest ->
      case string.pop_grapheme(rest) {
        Ok(#(drive, ":/" <> _)) ->
          case
            string.contains(
              "abcdefghijklmnopqrstuvwxyz",
              string.lowercase(drive),
            )
          {
            True -> rest
            False -> "/" <> rest
          }
        _ -> "/" <> rest
      }
    _ -> string.remove_prefix(raw_file, "file://")
  }
}

fn split_frame_location(rest: String) -> #(String, String) {
  use <- bool.guard(when: !string.ends_with(rest, ")"), return: #("", rest))
  case string.split_once(rest, " (") {
    Ok(#(fn_name, loc_with_paren)) if fn_name != "" -> {
      let loc = string.drop_end(loc_with_paren, 1)
      case loc == "" {
        True -> #("", rest)
        False -> #(fn_name, loc)
      }
    }
    _ -> #("", rest)
  }
}

fn split_location_line_col(location: String) -> Result(#(String, Int), Nil) {
  case list.reverse(string.split(location, ":")) {
    [col_str, line_str, ..file_rev] if file_rev != [] -> {
      use <- bool.guard(
        when: !is_digits(col_str) || !is_digits(line_str),
        return: Error(Nil),
      )
      use line_num <- result.try(int.parse(line_str))
      Ok(#(string.join(list.reverse(file_rev), ":"), line_num))
    }
    _ -> Error(Nil)
  }
}

fn is_digits(text: String) -> Bool {
  text != ""
  && list.all(string.to_graphemes(text), fn(ch) {
    string.contains("0123456789", ch)
  })
}

fn path_basename(path: String) -> String {
  let last_slash = string.split(path, "/") |> list.last |> result.unwrap("")
  let last_sep =
    string.split(last_slash, "\\") |> list.last |> result.unwrap("")
  string.to_option(last_sep) |> option.unwrap(path)
}

fn strip_extension(filename: String) -> String {
  case list.reverse(string.split(filename, ".")) {
    [ext, ..rest_rev] if rest_rev != [] && ext != "" ->
      string.join(list.reverse(rest_rev), ".")
    _ -> filename
  }
}

fn extract_function_name(raw_name: String) -> String {
  let cleaned =
    raw_name
    |> string.remove_prefix("async ")
    |> string.remove_prefix("new ")
  string.split(cleaned, ".")
  |> list.last
  |> result.unwrap("")
  |> string.to_option
  |> option.unwrap("<anonymous>")
}

fn gleam_error_decoder() -> decode.Decoder(Outcome) {
  use variant <- decode.field("gleam_error", decode.string)
  let default_message = case variant {
    "assert" -> "Assertion failed"
    "let_assert" -> "Let assert failed"
    "panic" | "todo" -> "Panic"
    _ -> ""
  }
  use message <- decode.optional_field("message", "", decode.string)
  use file <- decode.optional_field("file", "", decode.string)
  use line <- decode.optional_field("line", 0, decode.int)

  let resolved_message =
    string.to_option(message) |> option.unwrap(default_message)
  let location = test_failure.location(file, line)

  let kind_decoder = case variant {
    "assert" -> {
      use start <- decode.optional_field("start", 0, decode.int)
      use end <- decode.optional_field("end", 0, decode.int)
      use assert_kind <- decode.then(decode_native_assert_kind())
      decode.success(test_failure.Assert(
        message: resolved_message,
        span: test_failure.byte_span(start, end),
        kind: assert_kind,
      ))
    }
    "let_assert" -> {
      use start <- decode.optional_field("start", 0, decode.int)
      use end <- decode.optional_field("end", 0, decode.int)
      use value <- decode.optional_field("value", "", decode.string)
      decode.success(test_failure.LetAssert(
        message: resolved_message,
        span: test_failure.byte_span(start, end),
        value:,
      ))
    }
    "panic" -> decode.success(test_failure.Panic(message: resolved_message))
    "todo" -> decode.success(test_failure.Todo(message: resolved_message))
    _ -> decode.success(test_failure.Generic(message: resolved_message))
  }

  use kind <- decode.then(kind_decoder)
  decode.success(Failed(test_failure.TestFailure(location:, kind:)))
}

fn decode_native_assert_kind() -> decode.Decoder(test_failure.AssertKind) {
  use tag <- decode.optional_field("kind", "", decode.string)
  case tag {
    "binary_operator" -> {
      use operator <- decode.optional_field("operator", "==", decode.string)
      use left <- decode.optional_field(
        "left",
        test_failure.Unevaluated,
        decode_expr_kind(),
      )
      use right <- decode.optional_field(
        "right",
        test_failure.Unevaluated,
        decode_expr_kind(),
      )
      decode.success(test_failure.BinaryOperator(operator:, left:, right:))
    }
    "function_call" -> {
      use args <- decode.optional_field(
        "arguments",
        [],
        decode.list(decode_expr_kind()),
      )
      decode.success(test_failure.FunctionCall(args))
    }
    _ -> decode.success(test_failure.OtherExpression)
  }
}

fn decode_expr_kind() -> decode.Decoder(test_failure.ExprKind) {
  use tag <- decode.optional_field("kind", "", decode.string)
  case tag {
    "literal" -> {
      use value <- decode.optional_field("value", "", decode.string)
      decode.success(test_failure.Literal(value))
    }
    "expression" -> {
      use value <- decode.optional_field("value", "", decode.string)
      decode.success(test_failure.Expression(value))
    }
    _ -> decode.success(test_failure.Unevaluated)
  }
}
