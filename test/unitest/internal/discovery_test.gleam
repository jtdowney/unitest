import gleam/bit_array
import gleam/int
import gleam/list
import gleam/option
import gleam/string
import qcheck
import simplifile
import temporary
import unitest/internal/discovery

fn line_at(source: String, offset: Int) -> Int {
  discovery.byte_offset_to_line(discovery.newline_positions(source), offset)
}

fn parsed_test_name(t: discovery.ParsedTest) -> String {
  t.name
}

fn parsed_test_tags(t: discovery.ParsedTest) -> List(String) {
  t.tags
}

fn read_fixture(name: String) -> String {
  let assert Ok(source) = simplifile.read("test/fixtures/discovery/" <> name)
  source
}

fn sort_tests(tests: List(discovery.ParsedTest)) -> List(discovery.ParsedTest) {
  list.sort(tests, fn(a, b) { string.compare(a.name, b.name) })
}

pub fn byte_offset_to_line_always_positive_property_test() {
  let gen = qcheck.tuple2(qcheck.bounded_int(1, 100), qcheck.bounded_int(0, 50))
  use pair <- qcheck.given(gen)
  let #(line_count, offset_within) = pair
  let source =
    list.repeat("line", line_count)
    |> string.join("\n")
  let max_offset = bit_array.byte_size(bit_array.from_string(source)) - 1
  let offset = int.clamp(offset_within, 0, int.max(0, max_offset))
  assert line_at(source, offset) >= 1
}

pub fn byte_offset_to_line_monotonic_test() {
  let source = "abcd\nabcd\nabcd"
  let first_newline = 4
  let second_newline = 9
  assert line_at(source, first_newline - 1) == 1
  assert line_at(source, first_newline + 1) == 2
  assert line_at(source, second_newline + 1) == 3
}

pub fn byte_offset_to_line_offset_zero_is_line_one_property_test() {
  use line_count <- qcheck.given(qcheck.bounded_int(1, 100))
  let source =
    list.repeat("line", line_count)
    |> string.join("\n")
  assert line_at(source, 0) == 1
}

pub fn line_span_after_non_ascii_text_test() {
  let source = read_fixture("non_ascii.gleam.txt")
  let assert Ok([parsed]) = discovery.parse_module(source)
  assert line_at(source, parsed.byte_span.start) == 3
  assert line_at(source, parsed.byte_span.end) == 5
}

pub fn target_shorthands_are_expanded_test() {
  let source = read_fixture("target_shorthands.gleam.txt")
  let assert Ok(js) =
    discovery.parse_module_for_target(source, discovery.JavaScript)
  let assert Ok(erl) =
    discovery.parse_module_for_target(source, discovery.Erlang)
  assert list.map(js, parsed_test_name) == ["js_test"]
  assert list.map(erl, parsed_test_name) == ["erl_test"]
}

pub fn tags_list_spread_records_offset_test() {
  let source = read_fixture("tags_spread.gleam.txt")
  let assert Ok([parsed]) = discovery.parse_module(source)
  assert parsed_test_tags(parsed) == ["slow"]
  assert list.length(parsed.non_literal_tag_offsets) == 1
}

pub fn detects_public_test_functions_test() {
  let assert Ok(tests) = discovery.parse_module(read_fixture("plain.gleam.txt"))
  let sorted = sort_tests(tests)
  assert list.map(sorted, parsed_test_name) == ["first_test", "second_test"]
  assert list.map(sorted, parsed_test_tags) == [[], []]
}

pub fn ignores_non_public_functions_test() {
  let result = discovery.parse_module(read_fixture("non_public.gleam.txt"))
  assert result == Ok([])
}

pub fn non_literal_tag_records_offset_test() {
  let source = read_fixture("non_literal_tag.gleam.txt")
  let assert Ok([parsed]) =
    discovery.parse_module_for_target(source, discovery.Erlang)
  assert parsed_test_tags(parsed) == []
  assert list.length(parsed.non_literal_tag_offsets) == 1
}

pub fn parse_module_captures_byte_spans_test() {
  let assert Ok(tests) = discovery.parse_module(read_fixture("plain.gleam.txt"))
  let sorted = sort_tests(tests)
  let assert [first, second] = sorted
  assert first.byte_span.start < second.byte_span.start
  assert first.byte_span.start == 0
}

pub fn parses_tags_per_function_test() {
  let assert Ok(tests) = discovery.parse_module(read_fixture("tags.gleam.txt"))
  let sorted = sort_tests(tests)
  assert list.map(sorted, parsed_test_name)
    == [
      "multiple_tags_test", "single_tag_test", "tags_list_test", "untagged_test",
    ]
  assert list.map(sorted, parsed_test_tags)
    == [["slow", "db"], ["slow"], ["slow", "integration"], []]
}

pub fn partition_discoveries_collects_errors_test() {
  let sig =
    discovery.SignatureError(
      path: "test/sig_test.gleam",
      line: 3,
      name: "bad_test",
      arity: 1,
    )
  let parse1 =
    discovery.ParseError(
      path: "test/bad_one.gleam",
      line: option.Some(1),
      detail: "unexpected token LeftBrace",
    )
  let parse2 =
    discovery.ParseError(
      path: "test/bad_two.gleam",
      line: option.None,
      detail: "unexpected end of input",
    )
  let results = [
    Ok(#([], [])),
    Error(discovery.ReadError(
      path: "test/unreadable.gleam",
      error: simplifile.Eacces,
    )),
    Error(discovery.ParseFailure(parse1)),
    Error(discovery.ParseFailure(parse2)),
    Error(discovery.InvalidSignatures([sig])),
  ]
  assert discovery.partition(results)
    == Error(
      discovery.ModuleErrors(
        read_errors: [#("test/unreadable.gleam", simplifile.Eacces)],
        parse_errors: [parse1, parse2],
        invalid_signatures: [sig],
      ),
    )
}

pub fn partition_discoveries_collects_tag_warnings_test() {
  let results = [Ok(#([], ["test/a_test.gleam:4"])), Ok(#([], []))]
  assert discovery.partition(results)
    == Ok(discovery.Discovery(tests: [], tag_warnings: ["test/a_test.gleam:4"]))
}

pub fn partition_discoveries_returns_tests_in_input_order_test() {
  let first =
    discovery.Test(
      module: "a",
      name: "x_test",
      tags: [],
      file_path: "a.gleam",
      line_span: discovery.LineSpan(start_line: 1, end_line: 2),
    )
  let second =
    discovery.Test(
      module: "b",
      name: "y_test",
      tags: [],
      file_path: "b.gleam",
      line_span: discovery.LineSpan(start_line: 1, end_line: 2),
    )
  assert discovery.partition([Ok(#([first], [])), Ok(#([second], []))])
    == Ok(discovery.Discovery(tests: [first, second], tag_warnings: []))
}

pub fn path_to_module_test() {
  assert discovery.path_to_module(directory: "test", path: "test/my_test.gleam")
    == "my_test"
  assert discovery.path_to_module(
      directory: "test",
      path: "test/foo/bar_test.gleam",
    )
    == "foo/bar_test"
  assert discovery.path_to_module(
      directory: "test",
      path: "test/a/b/c_test.gleam",
    )
    == "a/b/c_test"
  assert discovery.path_to_module(
      directory: "test/",
      path: "test/my_test.gleam",
    )
    == "my_test"
}

pub fn target_filter_keeps_erlang_only_test() {
  let assert Ok(tests) =
    discovery.parse_module_for_target(
      read_fixture("target_annotations.gleam.txt"),
      discovery.Erlang,
    )
  assert list.map(sort_tests(tests), parsed_test_name)
    == ["erlang_only_test", "plain_test"]
}

pub fn target_filter_keeps_javascript_only_test() {
  let assert Ok(tests) =
    discovery.parse_module_for_target(
      read_fixture("target_annotations.gleam.txt"),
      discovery.JavaScript,
    )
  assert list.map(sort_tests(tests), parsed_test_name)
    == ["javascript_only_test", "plain_test"]
}

pub fn rejects_public_test_with_parameters_on_active_target_test() {
  let source = read_fixture("parameterized.gleam.txt")
  let assert Error(discovery.InvalidTestSignatures([first, second])) =
    discovery.parse_module_for_target(source, discovery.JavaScript)
  assert first.name == "bad_one_test"
  assert first.arity == 1
  assert second.name == "bad_two_test"
  assert second.arity == 2
}

pub fn allows_parameterized_private_or_inactive_target_functions_test() {
  let source =
    "fn helper_test(x: Int) { x }\n@target(erlang)\npub fn erl_only_test(x: Int) { x }\npub fn real_test() { Nil }\n"
  let assert Ok([parsed]) =
    discovery.parse_module_for_target(source, discovery.JavaScript)
  assert parsed.name == "real_test"
}

pub fn from_directory_fails_on_unparseable_file_test() {
  let assert Ok(Nil) = {
    use dir <- temporary.create(temporary.directory())
    let broken = dir <> "/broken_test.gleam"
    let assert Ok(Nil) = simplifile.write(broken, "pub fn broken_test( {")
    let expected =
      discovery.ModuleErrors(
        read_errors: [],
        parse_errors: [
          discovery.ParseError(
            path: broken,
            line: option.Some(1),
            detail: "unexpected token LeftBrace",
          ),
        ],
        invalid_signatures: [],
      )
    assert discovery.from_directory(dir) == Error(expected)
    assert discovery.format_error(expected)
      == "Could not parse test files:\n  "
      <> broken
      <> ":1: unexpected token LeftBrace"
    Nil
  }
}

pub fn from_directory_fails_on_invalid_signature_with_line_test() {
  let assert Ok(Nil) = {
    use dir <- temporary.create(temporary.directory())
    let path = dir <> "/sig_test.gleam"
    let assert Ok(Nil) =
      simplifile.write(
        path,
        "pub fn ok_test() { Nil }\npub fn bad_test(x: Int) { x }\n",
      )
    let expected =
      discovery.ModuleErrors(
        read_errors: [],
        parse_errors: [],
        invalid_signatures: [
          discovery.SignatureError(path:, line: 2, name: "bad_test", arity: 1),
        ],
      )
    assert discovery.from_directory(dir) == Error(expected)
    assert discovery.format_error(expected)
      == "Test functions must take 0 arguments:\n  " <> path <> ":2: bad_test/1"
    Nil
  }
}

pub fn format_error_formats_directory_and_read_errors_test() {
  let dir_msg =
    discovery.format_error(discovery.DirectoryError(simplifile.Enoent))
  assert dir_msg
    == "Could not read test directory: "
    <> simplifile.describe_error(simplifile.Enoent)

  let read_msg =
    discovery.format_error(
      discovery.ModuleErrors(
        read_errors: [#("test/unreadable_test.gleam", simplifile.Eacces)],
        parse_errors: [],
        invalid_signatures: [],
      ),
    )
  assert read_msg
    == "Could not read test files:\n  test/unreadable_test.gleam: "
    <> simplifile.describe_error(simplifile.Eacces)

  let parse_msg =
    discovery.format_error(
      discovery.ModuleErrors(
        read_errors: [],
        parse_errors: [
          discovery.ParseError(
            path: "test/broken_test.gleam",
            line: option.Some(4),
            detail: "unexpected token LeftBrace",
          ),
          discovery.ParseError(
            path: "test/eof_test.gleam",
            line: option.None,
            detail: "unexpected end of input",
          ),
        ],
        invalid_signatures: [],
      ),
    )
  assert parse_msg
    == "Could not parse test files:\n  test/broken_test.gleam:4: unexpected token LeftBrace\n  test/eof_test.gleam: unexpected end of input"
}
