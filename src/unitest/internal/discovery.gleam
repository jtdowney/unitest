import glance
import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/order
import gleam/result
import gleam/string
import simplifile
import unitest/internal/utils

const gleam_extension = ".gleam"

const test_directory = "test"

pub type Target {
  Erlang
  JavaScript
}

@target(erlang)
const current_target = Erlang

@target(javascript)
const current_target = JavaScript

pub type LineSpan {
  LineSpan(start_line: Int, end_line: Int)
}

pub type Test {
  Test(
    module: String,
    name: String,
    tags: List(String),
    file_path: String,
    line_span: LineSpan,
  )
}

pub fn compare(a: Test, b: Test) -> order.Order {
  string.compare(a.module, b.module)
  |> order.break_tie(string.compare(a.name, b.name))
}

pub type ParsedTest {
  ParsedTest(
    name: String,
    tags: List(String),
    byte_span: glance.Span,
    non_literal_tag_offsets: List(Int),
  )
}

pub type ParsedSignatureError {
  ParsedSignatureError(name: String, arity: Int, byte_offset: Int)
}

pub type ParseModuleError {
  GlanceError(glance.Error)
  InvalidTestSignatures(List(ParsedSignatureError))
}

pub type SignatureError {
  SignatureError(path: String, line: Int, name: String, arity: Int)
}

pub type ParseError {
  ParseError(path: String, line: Option(Int), detail: String)
}

pub type Error {
  DirectoryError(simplifile.FileError)
  ModuleErrors(
    read_errors: List(#(String, simplifile.FileError)),
    parse_errors: List(ParseError),
    invalid_signatures: List(SignatureError),
  )
}

pub type FileError {
  ReadError(path: String, error: simplifile.FileError)
  ParseFailure(ParseError)
  InvalidSignatures(List(SignatureError))
}

pub type Discovery {
  Discovery(tests: List(Test), tag_warnings: List(String))
}

pub fn path_to_module(
  directory directory: String,
  path path: String,
) -> String {
  let trimmed = string.trim_end(directory)
  let prefix = case string.ends_with(trimmed, "/") {
    True -> trimmed
    False -> trimmed <> "/"
  }
  path
  |> string.remove_prefix(prefix)
  |> string.remove_suffix(gleam_extension)
}

pub fn newline_positions(source: String) -> List(Int) {
  let #(_, positions) =
    list.fold(string.split(source, "\n"), #(0, []), fn(acc, line) {
      let newline = acc.0 + string.code_unit_size(line)
      #(newline + 1, [newline, ..acc.1])
    })
  positions |> list.drop(1) |> list.reverse
}

pub fn byte_offset_to_line(newlines: List(Int), byte_offset: Int) -> Int {
  list.count(newlines, fn(position) { position < byte_offset }) + 1
}

pub fn from_fs() -> Result(Discovery, Error) {
  from_directory(test_directory)
}

pub fn from_directory(directory: String) -> Result(Discovery, Error) {
  use files <- result.try(
    simplifile.get_files(directory)
    |> result.map_error(DirectoryError),
  )
  files
  |> list.filter(string.ends_with(_, gleam_extension))
  |> list.map(discover_tests_in_file(directory, _))
  |> partition
}

pub fn format_error(error: Error) -> String {
  case error {
    DirectoryError(err) ->
      "Could not read test directory: " <> simplifile.describe_error(err)
    ModuleErrors(read_errors:, parse_errors:, invalid_signatures:) ->
      [
        format_read_errors(read_errors),
        format_parse_errors(parse_errors),
        format_signature_errors(invalid_signatures),
      ]
      |> utils.join_present("\n\n")
  }
}

fn format_read_errors(errors: List(#(String, simplifile.FileError))) -> String {
  case errors {
    [] -> ""
    _ ->
      "Could not read test files:\n"
      <> utils.indented_lines(
        list.map(errors, fn(pair) {
          pair.0 <> ": " <> simplifile.describe_error(pair.1)
        }),
      )
  }
}

fn format_parse_errors(errors: List(ParseError)) -> String {
  case errors {
    [] -> ""
    _ ->
      "Could not parse test files:\n"
      <> utils.indented_lines(
        list.map(errors, fn(err) {
          case err.line {
            option.Some(line) ->
              err.path <> ":" <> int.to_string(line) <> ": " <> err.detail
            option.None -> err.path <> ": " <> err.detail
          }
        }),
      )
  }
}

fn format_signature_errors(errors: List(SignatureError)) -> String {
  case errors {
    [] -> ""
    _ ->
      "Test functions must take 0 arguments:\n"
      <> utils.indented_lines(
        list.map(errors, fn(sig) {
          sig.path
          <> ":"
          <> int.to_string(sig.line)
          <> ": "
          <> sig.name
          <> "/"
          <> int.to_string(sig.arity)
        }),
      )
  }
}

pub fn partition(
  results: List(Result(#(List(Test), List(String)), FileError)),
) -> Result(Discovery, Error) {
  let #(discoveries, errors) = result.partition(results)
  case errors {
    [] -> {
      let #(test_lists, warning_lists) = list.unzip(list.reverse(discoveries))
      Ok(Discovery(
        tests: list.flatten(test_lists),
        tag_warnings: list.flatten(warning_lists),
      ))
    }
    _ -> {
      let #(read_errors, parse_errors, invalid_signatures) =
        list.fold(over: errors, from: #([], [], []), with: fn(acc, err) {
          let #(reads, parses, sigs) = acc
          case err {
            ReadError(path:, error:) -> #(
              [#(path, error), ..reads],
              parses,
              sigs,
            )
            ParseFailure(error) -> #(reads, [error, ..parses], sigs)
            InvalidSignatures(file_sigs) -> #(
              reads,
              parses,
              list.append(file_sigs, sigs),
            )
          }
        })

      Error(ModuleErrors(read_errors:, parse_errors:, invalid_signatures:))
    }
  }
}

fn discover_tests_in_file(
  directory: String,
  path: String,
) -> Result(#(List(Test), List(String)), FileError) {
  let module_name = path_to_module(directory:, path:)

  case simplifile.read(path) {
    Error(error) -> Error(ReadError(path:, error:))
    Ok(contents) -> tests_from_contents(path, module_name, contents)
  }
}

fn tests_from_contents(
  path: String,
  module_name: String,
  contents: String,
) -> Result(#(List(Test), List(String)), FileError) {
  let newlines = newline_positions(contents)
  case parse_module(contents) {
    Error(GlanceError(err)) -> {
      let #(line, detail) = case err {
        glance.UnexpectedEndOfInput -> #(option.None, "unexpected end of input")
        glance.UnexpectedToken(token:, position:) -> #(
          option.Some(byte_offset_to_line(newlines, position.byte_offset)),
          "unexpected token " <> string.inspect(token),
        )
      }
      Error(ParseFailure(ParseError(path:, line:, detail:)))
    }
    Error(InvalidTestSignatures(errors)) ->
      errors
      |> list.map(fn(err) {
        SignatureError(
          path:,
          line: byte_offset_to_line(newlines, err.byte_offset),
          name: err.name,
          arity: err.arity,
        )
      })
      |> InvalidSignatures
      |> Error
    Ok(parsed) -> {
      let tests =
        list.map(parsed, fn(test_) {
          let start_line = byte_offset_to_line(newlines, test_.byte_span.start)
          let end_line = byte_offset_to_line(newlines, test_.byte_span.end)
          Test(
            module: module_name,
            name: test_.name,
            tags: test_.tags,
            file_path: path,
            line_span: LineSpan(start_line, end_line),
          )
        })
      let warnings =
        list.flat_map(parsed, fn(test_) {
          list.map(test_.non_literal_tag_offsets, fn(offset) {
            path <> ":" <> int.to_string(byte_offset_to_line(newlines, offset))
          })
        })

      Ok(#(tests, warnings))
    }
  }
}

pub fn parse_module(
  source: String,
) -> Result(List(ParsedTest), ParseModuleError) {
  parse_module_for_target(source, current_target)
}

pub fn parse_module_for_target(
  source: String,
  target: Target,
) -> Result(List(ParsedTest), ParseModuleError) {
  use module <- result.try(
    glance.module(source)
    |> result.map_error(GlanceError),
  )
  let candidates =
    module.functions
    |> list.reverse
    |> list.filter(fn(def) {
      let func = def.definition
      func.publicity == glance.Public
      && string.ends_with(func.name, "_test")
      && is_available_for_target(def.attributes, target)
    })
  let #(valid, invalid) =
    list.partition(candidates, fn(def) { def.definition.parameters == [] })
  case invalid {
    [] -> Ok(list.map(valid, fn(def) { parse_function(def.definition) }))
    _ ->
      invalid
      |> list.map(fn(def) {
        let func = def.definition
        ParsedSignatureError(
          name: func.name,
          arity: list.length(func.parameters),
          byte_offset: func.location.start,
        )
      })
      |> InvalidTestSignatures
      |> Error
  }
}

fn is_available_for_target(
  attributes: List(glance.Attribute),
  target: Target,
) -> Bool {
  case list.find(attributes, fn(attr) { attr.name == "target" }) {
    Error(Nil) -> True
    Ok(glance.Attribute(arguments: [glance.Variable(name:, ..)], ..)) ->
      parse_target(name) == Ok(target)
    Ok(_) -> True
  }
}

fn parse_target(name: String) -> Result(Target, Nil) {
  case name {
    "erlang" | "erl" -> Ok(Erlang)
    "javascript" | "js" -> Ok(JavaScript)
    _ -> Error(Nil)
  }
}

type TagExtraction {
  TagExtraction(tags: List(String), non_literal_offsets: List(Int))
}

const no_tags = TagExtraction(tags: [], non_literal_offsets: [])

fn parse_function(func: glance.Function) -> ParsedTest {
  let extractions = list.map(func.body, extract_tags_from_statement)
  let tags =
    extractions
    |> list.flat_map(fn(extraction) { extraction.tags })
    |> list.unique
  let non_literal_tag_offsets =
    list.flat_map(extractions, fn(extraction) { extraction.non_literal_offsets })
  ParsedTest(
    name: func.name,
    tags:,
    byte_span: func.location,
    non_literal_tag_offsets:,
  )
}

fn extract_tags_from_statement(stmt: glance.Statement) -> TagExtraction {
  case stmt {
    glance.Use(function: func, ..) -> extract_tags_from_expr(func)
    glance.Expression(expr) -> extract_tags_from_expr(expr)
    _ -> no_tags
  }
}

fn extract_tags_from_expr(expr: glance.Expression) -> TagExtraction {
  case expr {
    glance.Call(
      function: glance.FieldAccess(
        container: glance.Variable(name: "unitest", ..),
        label: "tag",
        ..,
      ),
      arguments: args,
      location:,
    ) -> extract_single_tag(args, location)
    glance.Call(
      function: glance.FieldAccess(
        container: glance.Variable(name: "unitest", ..),
        label: "tags",
        ..,
      ),
      arguments: args,
      location:,
    ) -> extract_tags_list(args, location)
    _ -> no_tags
  }
}

fn extract_single_tag(
  args: List(glance.Field(glance.Expression)),
  location: glance.Span,
) -> TagExtraction {
  case args {
    [glance.UnlabelledField(glance.String(value: tag, ..)), ..] ->
      TagExtraction(tags: [tag], non_literal_offsets: [])
    _ -> TagExtraction(tags: [], non_literal_offsets: [location.start])
  }
}

fn extract_tags_list(
  args: List(glance.Field(glance.Expression)),
  location: glance.Span,
) -> TagExtraction {
  case args {
    [glance.UnlabelledField(glance.List(elements:, rest: option.None, ..)), ..] ->
      tags_from_elements(elements, location)
    [
      glance.UnlabelledField(glance.List(elements:, rest: option.Some(_), ..)),
      ..
    ] ->
      TagExtraction(
        ..tags_from_elements(elements, location),
        non_literal_offsets: [location.start],
      )
    _ -> TagExtraction(tags: [], non_literal_offsets: [location.start])
  }
}

fn tags_from_elements(
  elements: List(glance.Expression),
  location: glance.Span,
) -> TagExtraction {
  let tags =
    list.filter_map(elements, fn(element) {
      case element {
        glance.String(value: tag, ..) -> Ok(tag)
        _ -> Error(Nil)
      }
    })
  case list.length(tags) == list.length(elements) {
    True -> TagExtraction(tags:, non_literal_offsets: [])
    False -> TagExtraction(tags:, non_literal_offsets: [location.start])
  }
}
