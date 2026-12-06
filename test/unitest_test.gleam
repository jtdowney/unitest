import birdie
import gleam/int
import gleam/list
import gleam/option.{type Option}
import gleam/string
import gleam/time/duration
import simplifile
import support
import unitest
import unitest/internal/discovery
import unitest/internal/outcome.{type Outcome}
import unitest/internal/pool
import unitest/internal/test_failure

pub fn main() -> Nil {
  unitest.defaults()
  |> unitest.auto_workers
  |> unitest.run
}

fn default_opts() -> unitest.CliOptions {
  unitest.CliOptions(
    seed: option.None,
    filter: unitest.Filter(location: unitest.AllLocations, tag: option.None),
    no_color: False,
    workers: option.None,
    timeout: option.None,
    trace: False,
    slowest: option.None,
    json_report: option.None,
    junit_report: option.None,
  )
}

fn make_result(
  item: discovery.Test,
  outcome: Outcome,
  duration_ms: Int,
) -> outcome.TestResult {
  outcome.TestResult(
    item:,
    outcome:,
    duration: duration.milliseconds(duration_ms),
  )
}

fn make_test(
  module: String,
  name: String,
  tags: List(String),
) -> discovery.Test {
  make_test_at(
    module:,
    name:,
    tags:,
    path: "test/" <> module <> ".gleam",
    start_line: 1,
    end_line: 100,
  )
}

fn make_test_at(
  module module: String,
  name name: String,
  tags tags: List(String),
  path path: String,
  start_line start_line: Int,
  end_line end_line: Int,
) -> discovery.Test {
  discovery.Test(
    module:,
    name:,
    tags:,
    file_path: path,
    line_span: discovery.LineSpan(start_line, end_line),
  )
}

fn make_cli_opts(
  location: unitest.LocationFilter,
  tag: Option(String),
) -> unitest.CliOptions {
  unitest.CliOptions(..default_opts(), filter: unitest.Filter(location:, tag:))
}

fn resolve_package_name_with_content(
  content: String,
) -> Result(String, String) {
  use dir <- support.with_temp_dir()
  let path = dir <> "/gleam.toml"
  let assert Ok(Nil) = simplifile.write(to: path, contents: content)
  unitest.resolve_package_name(path)
}

pub fn exit_code_one_when_failures_test() {
  let report =
    unitest.Report(
      passed: 4,
      failed: 1,
      skipped: 0,
      failures: [],
      slowest: [],
      seed: 1,
      runtime: duration.milliseconds(100),
    )
  assert unitest.exit_code(report) == 1
}

pub fn exit_code_zero_when_no_failures_test() {
  let report =
    unitest.Report(
      passed: 5,
      failed: 0,
      skipped: 1,
      failures: [],
      slowest: [],
      seed: 1,
      runtime: duration.milliseconds(100),
    )
  assert unitest.exit_code(report) == 0
}

pub fn parse_package_name_empty_content_returns_error_test() {
  assert unitest.parse_package_name("") == Error(Nil)
}

pub fn parse_package_name_extracts_name_test() {
  let content = "name = \"unitest\"\nversion = \"1.0.0\""
  assert unitest.parse_package_name(content) == Ok("unitest")
}

pub fn parse_package_name_finds_first_name_line_test() {
  let content = "description = \"test\"\nname = \"found\"\nother = \"stuff\""
  assert unitest.parse_package_name(content) == Ok("found")
}

pub fn parse_package_name_ignores_key_with_name_prefix_test() {
  let content = "named_dep = \">= 1.0.0\"\nname = \"realpkg\""
  assert unitest.parse_package_name(content) == Ok("realpkg")
}

pub fn parse_package_name_malformed_line_returns_error_test() {
  let content = "name = noquotes"
  assert unitest.parse_package_name(content) == Error(Nil)
}

pub fn parse_package_name_missing_name_returns_error_test() {
  let content = "version = \"1.0.0\"\ndescription = \"no name here\""
  assert unitest.parse_package_name(content) == Error(Nil)
}

pub fn parse_package_name_with_leading_whitespace_test() {
  let content = "  name = \"mypackage\"\n"
  assert unitest.parse_package_name(content) == Ok("mypackage")
}

pub fn resolve_cli_action_keeps_help_non_fatal_test() {
  let assert Error(help_text) = unitest.parse_cli_args(["--help"])
  assert unitest.resolve_cli_action(["--help"])
    == unitest.ShowHelp(message: help_text)
}

pub fn resolve_cli_action_keeps_short_help_non_fatal_test() {
  let assert Error(help_text) = unitest.parse_cli_args(["-h"])
  assert unitest.resolve_cli_action(["-h"])
    == unitest.ShowHelp(message: help_text)
}

pub fn resolve_cli_action_marks_validation_errors_fatal_test() {
  assert unitest.resolve_cli_action(["--workers", "0"])
    == unitest.ShowCliError(message: "Workers must be positive")
}

pub fn resolve_cli_action_does_not_treat_help_option_values_as_help_test() {
  let assert Error(help_text) = unitest.parse_cli_args(["--help"])
  assert unitest.resolve_cli_action(["--workers", "-h"])
    == unitest.ShowCliError(
      message: "Invalid --workers value: '-h'. Expected a positive integer or 'auto'",
    )
  assert unitest.resolve_cli_action(["--tag", "-h", "--unknown"])
    == unitest.ShowCliError(message: "Unexpected arguments: --unknown")
  assert unitest.resolve_cli_action(["--", "-h", "extra.gleam"])
    == unitest.ShowCliError(message: "Unexpected arguments: extra.gleam")
  assert unitest.resolve_cli_action(["--workers", "0", "--help"])
    == unitest.ShowHelp(message: help_text)
}

pub fn resolve_cli_action_runs_valid_args_test() {
  assert unitest.resolve_cli_action(["--workers", "4"])
    == unitest.RunWithCliOptions(
      unitest.CliOptions(
        ..default_opts(),
        workers: option.Some(unitest.FixedWorkers(4)),
      ),
    )
}

pub fn resolve_package_name_returns_name_for_valid_file_test() {
  assert resolve_package_name_with_content(
      "name = \"unitest\"\nversion = \"1.0.0\"",
    )
    == Ok("unitest")
}

pub fn resolve_package_name_returns_parse_error_test() {
  assert resolve_package_name_with_content("version = \"1.0.0\"")
    == Error("Error: Could not find 'name' in gleam.toml")
}

pub fn resolve_package_name_returns_read_error_test() {
  assert unitest.resolve_package_name(
      "/nonexistent-unitest-dir-for-test/gleam.toml",
    )
    == Error("Error: Could not read gleam.toml")
}

pub fn file_and_tag_combined_test() {
  let result = unitest.parse_cli_args(["test/foo.gleam", "--tag", "slow"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFile("test/foo.gleam"),
      tag: option.Some("slow"),
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn file_with_seed_test() {
  let result = unitest.parse_cli_args(["test/foo.gleam", "--seed", "42"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFile("test/foo.gleam"),
      tag: option.None,
    )
  assert result
    == Ok(unitest.CliOptions(..default_opts(), seed: option.Some(42), filter:))
}

pub fn parse_accepts_timeout_test() {
  let assert Ok(opts) = unitest.parse_cli_args(["--timeout", "5000"])
  assert opts.timeout == option.Some(duration.milliseconds(5000))
}

pub fn parse_accepts_zero_timeout_test() {
  let assert Ok(opts) = unitest.parse_cli_args(["--timeout", "0"])
  assert opts.timeout == option.Some(duration.milliseconds(0))
}

pub fn parse_empty_args_test() {
  let result = unitest.parse_cli_args([])
  assert result == Ok(default_opts())
}

pub fn parse_file_backslash_relative_path_test() {
  let result = unitest.parse_cli_args(["test\\foo_test.gleam:10"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFileAtLine(path: "test/foo_test.gleam", line: 10),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_invalid_line_test() {
  let result = unitest.parse_cli_args(["foo_test.gleam:abc"])
  assert result == Error("Invalid line number in file filter: 'abc'")
}

pub fn parse_file_negative_line_test() {
  let result = unitest.parse_cli_args(["foo_test.gleam:-5"])
  assert result == Error("Line number must be positive in file filter: '-5'")
}

pub fn parse_file_positional_arg_test() {
  let result = unitest.parse_cli_args(["test/foo_test.gleam"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFile("test/foo_test.gleam"),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_relative_path_test() {
  let result = unitest.parse_cli_args(["foo_test.gleam:10"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFileAtLine(path: "foo_test.gleam", line: 10),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_windows_absolute_path_test() {
  let result = unitest.parse_cli_args(["C:\\proj\\test\\foo_test.gleam"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFile("C:/proj/test/foo_test.gleam"),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_windows_absolute_path_with_line_test() {
  let result = unitest.parse_cli_args(["C:\\proj\\test\\foo_test.gleam:42"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFileAtLine(
        path: "C:/proj/test/foo_test.gleam",
        line: 42,
      ),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_with_line_positional_test() {
  let result = unitest.parse_cli_args(["test/foo_test.gleam:42"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyFileAtLine(path: "test/foo_test.gleam", line: 42),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_file_zero_line_test() {
  let result = unitest.parse_cli_args(["foo_test.gleam:0"])
  assert result == Error("Line number must be positive in file filter: '0'")
}

pub fn parse_no_color_flag_test() {
  let result = unitest.parse_cli_args(["--no-color"])
  assert result == Ok(unitest.CliOptions(..default_opts(), no_color: True))
}

pub fn parse_rejects_conflicting_file_and_test_filter_test() {
  assert unitest.parse_cli_args(["baz.gleam", "--test", "foo.bar_test"])
    == Error("Cannot combine --test with a file filter")
}

pub fn parse_trace_and_slowest_flags_test() {
  let assert Ok(opts) = unitest.parse_cli_args(["--trace", "--slowest", "5"])
  assert opts.trace == True
  assert opts.slowest == option.Some(5)
}

pub fn parse_rejects_non_positive_slowest_test() {
  assert unitest.parse_cli_args(["--slowest", "0"])
    == Error("Slowest count must be positive")
  assert unitest.parse_cli_args(["--slowest", "-2"])
    == Error("Slowest count must be positive")
}

pub fn parse_rejects_invalid_test_filters_test() {
  assert unitest.parse_cli_args(["--test", "foo_test"])
    == Error(
      "Invalid --test format: 'foo_test'. Expected: module/path.function_name",
    )
  assert unitest.parse_cli_args(["--test", "some/module"])
    == Error(
      "Invalid --test format: 'some/module'. Expected: module/path.function_name",
    )
  assert unitest.parse_cli_args(["--test", "foo."])
    == Error(
      "Invalid --test format: 'foo.'. Expected: module/path.function_name",
    )
  assert unitest.parse_cli_args(["--test", ".bar_test"])
    == Error(
      "Invalid --test format: '.bar_test'. Expected: module/path.function_name",
    )
  assert unitest.parse_cli_args(["--test", "."])
    == Error("Invalid --test format: '.'. Expected: module/path.function_name")
}

pub fn parse_rejects_negative_timeout_test() {
  assert unitest.parse_cli_args(["--timeout", "-1"])
    == Error("Timeout must be zero or positive")
}

pub fn parse_rejects_non_positive_workers_test() {
  assert unitest.parse_cli_args(["--workers", "0"])
    == Error("Workers must be positive")
  assert unitest.parse_cli_args(["--workers", "-1"])
    == Error("Workers must be positive")
}

pub fn parse_rejects_unexpected_arguments_test() {
  assert unitest.parse_cli_args(["--reporter", "table"])
    == Error("Unexpected arguments: --reporter")
  assert unitest.parse_cli_args(["test/a_test.gleam", "test/b_test.gleam"])
    == Error("Unexpected arguments: test/b_test.gleam")
  assert unitest.parse_cli_args(["--seed=123"])
    == Error("Unexpected arguments: --seed=123")
}

pub fn parse_seed_test() {
  let result = unitest.parse_cli_args(["--seed", "123"])
  assert result
    == Ok(unitest.CliOptions(..default_opts(), seed: option.Some(123)))
}

pub fn parse_tag_filter_test() {
  let result = unitest.parse_cli_args(["--tag", "slow"])
  let filter =
    unitest.Filter(location: unitest.AllLocations, tag: option.Some("slow"))
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_test_filter_test() {
  let result = unitest.parse_cli_args(["--test", "foo/bar_test.some_test"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyTests(
        first: #("foo/bar_test", "some_test"),
        rest: [],
      ),
      tag: option.None,
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn parse_multiple_test_filters_test() {
  let result =
    unitest.parse_cli_args([
      "--test",
      "wibble_test.a_test",
      "--seed",
      "42",
      "--test",
      "wobble/wubble_test.b_test",
      "--test",
      "wibble_test.a_test",
      "--tag",
      "slow",
      "--trace",
    ])
  let filter =
    unitest.Filter(
      location: unitest.OnlyTests(first: #("wibble_test", "a_test"), rest: [
        #("wobble/wubble_test", "b_test"),
      ]),
      tag: option.Some("slow"),
    )
  assert result
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        seed: option.Some(42),
        filter:,
        trace: True,
      ),
    )
}

pub fn parse_rejects_invalid_repeated_test_filters_test() {
  assert unitest.parse_cli_args(["--test", "wibble.a_test", "--test"])
    == Error("missing required arg: --test, -t")
  assert unitest.parse_cli_args(["--test", "wibble.a_test", "--test", "bad"])
    == Error(
      "Invalid --test format: 'bad'. Expected: module/path.function_name",
    )
  assert unitest.parse_cli_args([
      "--test",
      "wibble.a_test",
      "--test",
      "wobble.b_test",
      "wubble.gleam",
    ])
    == Error("Cannot combine --test with a file filter")
}

pub fn parse_workers_test() {
  let result = unitest.parse_cli_args(["--workers", "4"])
  assert result
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        workers: option.Some(unitest.FixedWorkers(4)),
      ),
    )
}

pub fn parse_short_flags_test() {
  let result =
    unitest.parse_cli_args([
      "-t",
      "foo_test.a_test",
      "-t",
      "bar_test.b_test",
      "-j",
      "4",
      "-v",
    ])
  assert result
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        filter: unitest.Filter(
          location: unitest.OnlyTests(first: #("foo_test", "a_test"), rest: [
            #("bar_test", "b_test"),
          ]),
          tag: option.None,
        ),
        workers: option.Some(unitest.FixedWorkers(4)),
        trace: True,
      ),
    )
  assert unitest.parse_cli_args(["-j", "auto"])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        workers: option.Some(unitest.AutoWorkers),
      ),
    )
}

pub fn parse_workers_auto_test() {
  let result = unitest.parse_cli_args(["--workers", "auto"])
  assert result
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        workers: option.Some(unitest.AutoWorkers),
      ),
    )
}

pub fn parse_rejects_invalid_workers_test() {
  assert unitest.parse_cli_args(["--workers", "abc"])
    == Error(
      "Invalid --workers value: 'abc'. Expected a positive integer or 'auto'",
    )
}

pub fn resolve_workers_precedence_and_clamping_test() {
  assert unitest.resolve_workers(
      cli: option.Some(unitest.FixedWorkers(2)),
      option: unitest.AutoWorkers,
      detected: 8,
    )
    == 2
  assert unitest.resolve_workers(
      cli: option.Some(unitest.AutoWorkers),
      option: unitest.FixedWorkers(2),
      detected: 8,
    )
    == 8
  assert unitest.resolve_workers(
      cli: option.None,
      option: unitest.FixedWorkers(3),
      detected: 8,
    )
    == 3
  assert unitest.resolve_workers(
      cli: option.None,
      option: unitest.AutoWorkers,
      detected: 8,
    )
    == 8
  assert unitest.resolve_workers(
      cli: option.None,
      option: unitest.FixedWorkers(0),
      detected: 8,
    )
    == 1
  assert unitest.resolve_workers(
      cli: option.None,
      option: unitest.AutoWorkers,
      detected: 0,
    )
    == 1
}

pub fn default_workers_is_positive_test() {
  assert unitest.default_workers() >= 1
}

pub fn seed_combined_with_filter_test() {
  let result = unitest.parse_cli_args(["--seed", "42", "--tag", "slow"])
  let filter =
    unitest.Filter(location: unitest.AllLocations, tag: option.Some("slow"))
  assert result
    == Ok(unitest.CliOptions(..default_opts(), seed: option.Some(42), filter:))
}

pub fn test_takes_precedence_over_tag_test() {
  let result =
    unitest.parse_cli_args(["--test", "foo.bar_test", "--tag", "slow"])
  let filter =
    unitest.Filter(
      location: unitest.OnlyTests(first: #("foo", "bar_test"), rest: []),
      tag: option.Some("slow"),
    )
  assert result == Ok(unitest.CliOptions(..default_opts(), filter:))
}

pub fn format_trace_line_formats_pass_fail_skip_test() {
  let t = make_test("my/mod", "work_test", [])
  assert unitest.format_trace_line(make_result(t, outcome.Passed, 0), False)
    == "PASS  my/mod.work_test (< 1ms)"
  assert unitest.format_trace_line(
      make_result(t, outcome.Failed(support.generic_failure("x")), 14),
      False,
    )
    == "FAIL  my/mod.work_test (14ms)"
  assert unitest.format_trace_line(make_result(t, outcome.Skipped, 0), False)
    == "SKIP  my/mod.work_test"
  assert unitest.format_trace_line(make_result(t, outcome.Passed, 0), True)
    == "\u{001b}[32mPASS\u{001b}[39m  my/mod.work_test \u{001b}[2m(< 1ms)\u{001b}[22m"
  assert unitest.format_trace_line(
      make_result(t, outcome.Failed(support.generic_failure("x")), 14),
      True,
    )
    == "\u{001b}[31mFAIL\u{001b}[39m  my/mod.work_test \u{001b}[2m(14ms)\u{001b}[22m"
  assert unitest.format_trace_line(make_result(t, outcome.Skipped, 0), True)
    == "\u{001b}[33mSKIP\u{001b}[39m  my/mod.work_test"
}

pub fn render_summary_with_slowest_excludes_skipped_and_caps_header_count_test() {
  let r1 = make_result(make_test("b", "mid_test", []), outcome.Passed, 25)
  let r2 = make_result(make_test("a", "slow_test", []), outcome.Passed, 412)
  let r3 = make_result(make_test("c", "skip_test", []), outcome.Skipped, 999)
  let slowest = unitest.select_slowest([r1, r2, r3], option.Some(5))
  let report =
    unitest.Report(
      passed: 2,
      failed: 0,
      skipped: 1,
      failures: [],
      slowest:,
      seed: 7,
      runtime: duration.milliseconds(450),
    )
  unitest.render_summary(report, False)
  |> birdie.snap(
    "render_summary with slowest excludes skipped and caps header count",
  )
}

pub fn render_summary_with_single_slowest_uses_singular_header_test() {
  let r1 = make_result(make_test("a", "only_test", []), outcome.Passed, 42)
  let slowest = unitest.select_slowest([r1], option.Some(1))
  let report =
    unitest.Report(
      passed: 1,
      failed: 0,
      skipped: 0,
      failures: [],
      slowest:,
      seed: 7,
      runtime: duration.milliseconds(42),
    )
  unitest.render_summary(report, False)
  |> birdie.snap("render_summary with single slowest uses singular header")
}

pub fn select_slowest_breaks_ties_deterministically_by_module_and_name_test() {
  let r1 = make_result(make_test("b", "z_test", []), outcome.Passed, 50)
  let r2 = make_result(make_test("a", "b_test", []), outcome.Passed, 50)
  let r3 = make_result(make_test("a", "a_test", []), outcome.Passed, 50)
  let slowest = unitest.select_slowest([r1, r2, r3], option.Some(3))
  assert list.map(slowest, fn(r) { #(r.item.module, r.item.name) })
    == [#("a", "a_test"), #("a", "b_test"), #("b", "z_test")]
}

pub fn select_slowest_returns_empty_when_all_tests_skipped_test() {
  let skipped = make_result(make_test("a", "s_test", []), outcome.Skipped, 0)
  assert unitest.select_slowest([skipped], option.Some(3)) == []
}

pub fn ensure_location_backfills_missing_file_and_line_test() {
  let t =
    make_test_at(
      module: "foo",
      name: "bad_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 17,
      end_line: 24,
    )
  let result =
    make_result(t, outcome.Failed(support.generic_failure("boom")), 5)
  let normalized = unitest.ensure_location(result)
  let assert outcome.Failed(error) = normalized.outcome
  assert error.location
    == option.Some(test_failure.SourceLocation(file: "test/foo.gleam", line: 17))
}

pub fn ensure_location_backfills_when_only_line_is_zero_test() {
  let t =
    make_test_at(
      module: "foo",
      name: "bad_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 9,
      end_line: 12,
    )
  let partial =
    test_failure.TestFailure(
      location: test_failure.location("test/other.gleam", 0),
      kind: test_failure.Generic(message: "boom"),
    )
  let normalized =
    unitest.ensure_location(make_result(t, outcome.Failed(partial), 5))
  let assert outcome.Failed(error) = normalized.outcome
  assert error.location
    == option.Some(test_failure.SourceLocation(file: "test/foo.gleam", line: 9))
}

pub fn ensure_location_preserves_populated_location_test() {
  let t = make_test("foo", "bad_test", [])
  let located =
    test_failure.TestFailure(
      location: test_failure.location("test/exact.gleam", 42),
      kind: test_failure.Generic(message: "boom"),
    )
  let normalized =
    unitest.ensure_location(make_result(t, outcome.Failed(located), 5))
  let assert outcome.Failed(error) = normalized.outcome
  assert error.location
    == option.Some(test_failure.SourceLocation(
      file: "test/exact.gleam",
      line: 42,
    ))
}

pub fn ensure_location_leaves_passed_and_skipped_unchanged_test() {
  let t = make_test("foo", "ok_test", [])
  let passed = make_result(t, outcome.Passed, 3)
  let skipped = make_result(t, outcome.Skipped, 0)
  assert unitest.ensure_location(passed) == passed
  assert unitest.ensure_location(skipped) == skipped
}

pub fn summarize_results_counts_outcomes_and_populates_metadata_test() {
  let t1 = make_test("foo", "a_test", [])
  let t2 = make_test("foo", "b_test", [])
  let t3 = make_test("foo", "c_test", ["slow"])
  let t4 = make_test("foo", "d_test", [])
  let results = [
    make_result(t1, outcome.Passed, 12),
    make_result(t2, outcome.Failed(support.generic_failure("bad")), 35),
    make_result(t3, outcome.Skipped, 0),
    make_result(t4, outcome.Passed, 80),
  ]

  let report =
    unitest.summarize_results(
      results,
      seed: 42,
      runtime: duration.milliseconds(150),
      slowest: option.Some(2),
    )

  assert report.passed == 2
  assert report.failed == 1
  assert report.skipped == 1
  assert report.seed == 42
  assert report.runtime == duration.milliseconds(150)
  assert list.map(report.slowest, fn(r) { r.item.name }) == ["d_test", "b_test"]
}

pub fn summarize_results_preserves_failure_order_test() {
  let t1 =
    make_test_at(
      module: "m",
      name: "first_fail_test",
      tags: [],
      path: "test/m.gleam",
      start_line: 10,
      end_line: 15,
    )
  let t2 = make_test("m", "second_fail_test", [])
  let located =
    test_failure.TestFailure(
      location: test_failure.location("test/exact.gleam", 77),
      kind: test_failure.Generic(message: "exact"),
    )
  let results = [
    make_result(t1, outcome.Failed(support.generic_failure("first")), 5),
    make_result(t2, outcome.Failed(located), 8),
  ]

  let report =
    unitest.summarize_results(
      results,
      seed: 7,
      runtime: duration.milliseconds(20),
      slowest: option.None,
    )

  let assert [f1, f2] = report.failures
  assert f1.item == t1
  assert test_failure.message_text(f1.error) == "first"
  assert f1.duration == duration.milliseconds(5)
  assert f2.item == t2
  assert test_failure.message_text(f2.error) == "exact"
  assert f2.error.location
    == option.Some(test_failure.SourceLocation(
      file: "test/exact.gleam",
      line: 77,
    ))
  assert f2.duration == duration.milliseconds(8)
}

pub fn summarize_results_handles_many_skips_without_overflow_test() {
  let results =
    int.range(from: 0, to: 5000, with: [], run: fn(acc, i) {
      [
        make_result(
          make_test("m", "t" <> int.to_string(i) <> "_test", []),
          outcome.Skipped,
          0,
        ),
        ..acc
      ]
    })

  let report =
    unitest.summarize_results(
      results,
      seed: 1,
      runtime: duration.milliseconds(2),
      slowest: option.Some(3),
    )

  assert report.passed == 0
  assert report.failed == 0
  assert report.skipped == 5000
  assert report.slowest == []
}

pub fn file_and_tag_combined_by_name_test() {
  let t1 = make_test("foo", "slow_test", ["slow"])
  let t2 = make_test("foo", "fast_test", [])
  let t3 = make_test("bar", "slow_test", ["slow"])

  let result =
    unitest.plan(
      [t1, t2, t3],
      make_cli_opts(unitest.OnlyFile("foo.gleam"), option.Some("slow")),
      [],
    )

  assert result == Ok([pool.Run(t1)])
}

pub fn file_and_tag_combined_includes_matching_test() {
  let t1 =
    make_test_at(
      module: "foo",
      name: "slow_test",
      tags: ["slow"],
      path: "test/foo.gleam",
      start_line: 10,
      end_line: 20,
    )
  let t2 =
    make_test_at(
      module: "foo",
      name: "fast_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 25,
      end_line: 35,
    )

  let result =
    unitest.plan(
      [t1, t2],
      make_cli_opts(unitest.OnlyFile("test/foo.gleam"), option.Some("slow")),
      [],
    )

  assert result == Ok([pool.Run(t1)])
}

pub fn file_and_tag_excludes_wrong_file_test() {
  let t1 =
    make_test_at(
      module: "bar",
      name: "slow_test",
      tags: ["slow"],
      path: "test/bar.gleam",
      start_line: 10,
      end_line: 20,
    )

  let result =
    unitest.plan(
      [t1],
      make_cli_opts(unitest.OnlyFile("test/foo.gleam"), option.Some("slow")),
      [],
    )

  assert result == Error("No tests matched file test/foo.gleam and tag slow")
}

pub fn file_and_tag_excludes_wrong_tag_test() {
  let t1 =
    make_test_at(
      module: "foo",
      name: "fast_test",
      tags: ["fast"],
      path: "test/foo.gleam",
      start_line: 10,
      end_line: 20,
    )

  let result =
    unitest.plan(
      [t1],
      make_cli_opts(unitest.OnlyFile("test/foo.gleam"), option.Some("slow")),
      [],
    )

  assert result == Error("No tests matched file test/foo.gleam and tag slow")
}

pub fn file_at_line_filter_matches_span_test() {
  let t1 =
    make_test_at(
      module: "foo",
      name: "first_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 10,
      end_line: 20,
    )
  let t2 =
    make_test_at(
      module: "foo",
      name: "second_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 25,
      end_line: 35,
    )

  let result =
    unitest.plan(
      [t1, t2],
      make_cli_opts(
        unitest.OnlyFileAtLine(path: "test/foo.gleam", line: 15),
        option.None,
      ),
      [],
    )

  assert result == Ok([pool.Run(t1)])
}

pub fn file_at_line_no_match_returns_empty_test() {
  let t1 =
    make_test_at(
      module: "foo",
      name: "a_test",
      tags: [],
      path: "test/foo.gleam",
      start_line: 10,
      end_line: 20,
    )

  let result =
    unitest.plan(
      [t1],
      make_cli_opts(
        unitest.OnlyFileAtLine(path: "test/foo.gleam", line: 50),
        option.None,
      ),
      [],
    )

  assert result == Error("No tests matched file test/foo.gleam:50")
}

pub fn ignored_tags_cause_skip_test() {
  let t1 = make_test("foo", "fast_test", [])
  let t2 = make_test("foo", "slow_test", ["slow"])

  let result =
    unitest.plan([t1, t2], make_cli_opts(unitest.AllLocations, option.None), [
      "slow",
    ])

  assert result == Ok([pool.Run(t1), pool.Skip(t2)])
}

pub fn only_file_resolves_explicit_paths_test() {
  let assert Ok(cwd) = simplifile.current_directory()
  let assert Ok(project) = list.last(string.split(cwd, "/"))
  let t1 =
    make_test_at(
      module: "wibble",
      name: "a_test",
      tags: [],
      path: "test/wibble.gleam",
      start_line: 1,
      end_line: 5,
    )
  let t2 =
    make_test_at(
      module: "sub/wibble",
      name: "b_test",
      tags: [],
      path: "test/sub/wibble.gleam",
      start_line: 1,
      end_line: 5,
    )
  let plan_for = fn(path) {
    unitest.plan(
      [t1, t2],
      make_cli_opts(unitest.OnlyFile(path), option.None),
      [],
    )
  }

  assert plan_for("test/wibble.gleam") == Ok([pool.Run(t1)])
  assert plan_for(cwd <> "/test/wibble.gleam") == Ok([pool.Run(t1)])
  assert plan_for(cwd <> "//test/./wibble.gleam") == Ok([pool.Run(t1)])
  assert plan_for("./test/wibble.gleam") == Ok([pool.Run(t1)])
  assert plan_for("../" <> project <> "/test/wibble.gleam")
    == Ok([pool.Run(t1)])
  assert plan_for("./wibble.gleam")
    == Error("No tests matched file ./wibble.gleam")
  assert plan_for(cwd <> "/wibble.gleam")
    == Error("No tests matched file " <> cwd <> "/wibble.gleam")
  assert plan_for("wibble.gleam") == Ok([pool.Run(t1), pool.Run(t2)])
}

pub fn parse_file_path_with_colon_test() {
  assert unitest.parse_cli_args(["/srv/a:b/proj/test/wibble.gleam"])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        filter: unitest.Filter(
          location: unitest.OnlyFile("/srv/a:b/proj/test/wibble.gleam"),
          tag: option.None,
        ),
      ),
    )
}

pub fn parse_file_path_with_colon_and_line_test() {
  assert unitest.parse_cli_args(["/srv/a:b/proj/test/wibble.gleam:42"])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        filter: unitest.Filter(
          location: unitest.OnlyFileAtLine(
            path: "/srv/a:b/proj/test/wibble.gleam",
            line: 42,
          ),
          tag: option.None,
        ),
      ),
    )
}

pub fn only_file_absolute_path_outside_project_filter_test() {
  let t1 =
    make_test_at(
      module: "wibble",
      name: "a_test",
      tags: [],
      path: "test/wibble.gleam",
      start_line: 1,
      end_line: 5,
    )
  let result =
    unitest.plan(
      [t1],
      make_cli_opts(
        unitest.OnlyFile("/does/not/exist/test/wibble.gleam"),
        option.None,
      ),
      [],
    )

  assert result
    == Error("No tests matched file /does/not/exist/test/wibble.gleam")
}

pub fn only_tag_filter_test() {
  let t1 = make_test("foo", "fast_test", [])
  let t2 = make_test("foo", "slow_test", ["slow"])

  let result =
    unitest.plan(
      [t1, t2],
      make_cli_opts(unitest.AllLocations, option.Some("slow")),
      [],
    )

  assert result == Ok([pool.Run(t2)])
}

pub fn only_test_filter_test() {
  let t1 = make_test("foo", "a_test", [])
  let t2 = make_test("foo", "b_test", [])

  let result =
    unitest.plan(
      [t1, t2],
      make_cli_opts(
        unitest.OnlyTests(first: #("foo", "a_test"), rest: []),
        option.None,
      ),
      [],
    )

  assert result == Ok([pool.Run(t1)])
}

pub fn only_tests_filter_matches_multiple_test() {
  let t1 = make_test("wibble", "a_test", ["slow"])
  let t2 = make_test("wibble", "b_test", [])
  let t3 = make_test("wobble", "c_test", [])

  let result =
    unitest.plan(
      [t3, t1, t2],
      make_cli_opts(
        unitest.OnlyTests(first: #("wibble", "a_test"), rest: [
          #("wobble", "c_test"),
        ]),
        option.None,
      ),
      ["slow"],
    )

  assert result == Ok([pool.Run(t3), pool.Run(t1)])
}

pub fn plan_reports_unmatched_tests_test() {
  let t1 = make_test("wibble", "a_test", [])
  let t2 = make_test("wobble", "b_test", [])
  let two_targets =
    make_cli_opts(
      unitest.OnlyTests(first: #("wibble", "a_test"), rest: [
        #("wobble", "b_test"),
      ]),
      option.None,
    )
  let two_missing =
    make_cli_opts(
      unitest.OnlyTests(first: #("wibble", "a_test"), rest: [
        #("wibble_test", "no_such_test"),
        #("wobble_test", "typo_test"),
      ]),
      option.None,
    )
  let with_tag =
    make_cli_opts(
      unitest.OnlyTests(first: #("wibble_test", "a_test"), rest: [
        #("wobble_test", "b_test"),
      ]),
      option.Some("slow"),
    )

  assert unitest.plan([t1, t2], two_targets, [])
    == Ok([pool.Run(t1), pool.Run(t2)])
  assert unitest.plan([t1], two_targets, [])
    == Error("No tests matched test wobble.b_test")
  assert unitest.plan([t1], two_missing, [])
    == Error(
      "No tests matched: wibble_test.no_such_test, wobble_test.typo_test",
    )
  assert unitest.plan([], two_missing, [])
    == Error(
      "No tests matched: wibble.a_test, wibble_test.no_such_test, wobble_test.typo_test",
    )
  assert unitest.plan([t1], with_tag, [])
    == Error(
      "No tests matched: wibble_test.a_test, wobble_test.b_test (with tag slow)",
    )
}

pub fn no_match_message_describes_tag_filter_test() {
  let filter =
    unitest.Filter(location: unitest.AllLocations, tag: option.Some("slow"))
  assert unitest.no_match_message(filter) == "No tests matched tag slow"
}

pub fn no_match_message_describes_file_filter_test() {
  let filter =
    unitest.Filter(
      location: unitest.OnlyFile("test/foo_test.gleam"),
      tag: option.None,
    )
  assert unitest.no_match_message(filter)
    == "No tests matched file test/foo_test.gleam"
}

pub fn no_match_message_describes_test_filter_test() {
  let filter =
    unitest.Filter(
      location: unitest.OnlyTests(first: #("foo/bar_test", "a_test"), rest: []),
      tag: option.None,
    )
  assert unitest.no_match_message(filter)
    == "No tests matched test foo/bar_test.a_test"
}

pub fn no_match_message_combines_file_and_tag_test() {
  let filter =
    unitest.Filter(
      location: unitest.OnlyFileAtLine(path: "test/foo_test.gleam", line: 42),
      tag: option.Some("slow"),
    )
  assert unitest.no_match_message(filter)
    == "No tests matched file test/foo_test.gleam:42 and tag slow"
}

pub fn outcome_char_maps_variants_test() {
  assert unitest.outcome_char(outcome.Passed, False) == "."
  assert unitest.outcome_char(
      outcome.Failed(support.generic_failure("error")),
      False,
    )
    == "F"
  assert unitest.outcome_char(outcome.Skipped, False) == "S"
  assert unitest.outcome_char(outcome.Passed, True)
    == "\u{001b}[32m.\u{001b}[39m"
  assert unitest.outcome_char(
      outcome.Failed(support.generic_failure("error")),
      True,
    )
    == "\u{001b}[31mF\u{001b}[39m"
  assert unitest.outcome_char(outcome.Skipped, True)
    == "\u{001b}[33mS\u{001b}[39m"
}

pub fn plan_all_with_no_filter_test() {
  let t1 = make_test("foo", "a_test", [])
  let t2 = make_test("foo", "b_test", [])

  let result =
    unitest.plan([t1, t2], make_cli_opts(unitest.AllLocations, option.None), [])

  assert result == Ok([pool.Run(t1), pool.Run(t2)])
}

pub fn render_summary_multiple_failures_with_skipped_test() {
  let first_failure =
    unitest.FailureRecord(
      item: make_test("math_test", "addition_test", []),
      error: test_failure.TestFailure(
        location: test_failure.location("test/math_test.gleam", 12),
        kind: test_failure.Generic(message: "boom"),
      ),
      duration: duration.milliseconds(5),
    )
  let second_failure =
    unitest.FailureRecord(
      item: make_test("worker_test", "timeout_test", []),
      error: test_failure.TestFailure(
        location: test_failure.location("test/worker_test.gleam", 30),
        kind: test_failure.Timeout(timeout_ms: 1000),
      ),
      duration: duration.milliseconds(1000),
    )
  let report =
    unitest.Report(
      passed: 3,
      failed: 2,
      skipped: 2,
      failures: [first_failure, second_failure],
      slowest: [],
      seed: 99,
      runtime: duration.milliseconds(250),
    )
  unitest.render_summary(report, False)
  |> birdie.snap("render_summary with multiple failures and skipped")
}

pub fn render_summary_no_failures_test() {
  let report =
    unitest.Report(
      passed: 5,
      failed: 0,
      skipped: 0,
      failures: [],
      slowest: [],
      seed: 12_345,
      runtime: duration.milliseconds(100),
    )
  unitest.render_summary(report, False)
  |> birdie.snap("render_summary with no failures")
}

pub fn render_summary_one_failure_test() {
  let failure =
    unitest.FailureRecord(
      item: make_test("math_test", "addition_test", []),
      error: test_failure.TestFailure(
        location: test_failure.location("test/math_test.gleam", 12),
        kind: test_failure.Generic(message: "boom"),
      ),
      duration: duration.milliseconds(5),
    )
  let report =
    unitest.Report(
      passed: 2,
      failed: 1,
      skipped: 0,
      failures: [failure],
      slowest: [],
      seed: 42,
      runtime: duration.milliseconds(100),
    )
  unitest.render_summary(report, False)
  |> birdie.snap("render_summary with one failure")
}

pub fn tag_filter_overrides_ignored_tags_test() {
  let t1 = make_test("foo", "slow_test", ["slow"])

  let result =
    unitest.plan(
      [t1],
      make_cli_opts(unitest.AllLocations, option.Some("slow")),
      [
        "slow",
      ],
    )

  assert result == Ok([pool.Run(t1)])
}

pub fn resolve_color_treats_empty_no_color_env_as_enabled_test() {
  assert unitest.resolve_color(False, Error(Nil)) == True
  assert unitest.resolve_color(False, Ok("")) == True
  assert unitest.resolve_color(False, Ok("1")) == False
  assert unitest.resolve_color(True, Error(Nil)) == False
  assert unitest.resolve_color(True, Ok("")) == False
}

pub fn parse_json_report_file_test() {
  assert unitest.parse_cli_args(["--json-report", "report.json"])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        json_report: option.Some("report.json"),
      ),
    )
}

pub fn parse_json_report_rejects_empty_path_test() {
  assert unitest.parse_cli_args(["--json-report", ""])
    == Error("JSON report path cannot be empty")
}

pub fn parse_json_report_file_allows_trace_and_slowest_test() {
  assert unitest.parse_cli_args([
      "--json-report",
      "report.json",
      "--trace",
      "--slowest",
      "5",
    ])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        trace: True,
        slowest: option.Some(5),
        json_report: option.Some("report.json"),
      ),
    )
}

pub fn write_report_file_writes_file_with_trailing_newline_test() {
  use dir <- support.with_temp_dir()
  let path = dir <> "/report.json"
  let assert Ok(Nil) = unitest.write_report_file("JSON", path, "{\"seed\":1}")
  let assert Ok(contents) = simplifile.read(path)
  assert contents == "{\"seed\":1}\n"
  Nil
}

pub fn write_report_file_fails_when_parent_dir_missing_test() {
  use dir <- support.with_temp_dir()
  let path = dir <> "/missing/report.json"
  let assert Error(message) = unitest.write_report_file("JSON", path, "{}")
  assert message
    == "Error: Could not write JSON report to "
    <> path
    <> ": "
    <> simplifile.describe_error(simplifile.Enoent)
  assert simplifile.is_directory(dir <> "/missing") == Ok(False)
  Nil
}

pub fn parse_junit_report_file_test() {
  assert unitest.parse_cli_args(["--junit-report", "junit.xml"])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        junit_report: option.Some("junit.xml"),
      ),
    )
}

pub fn parse_junit_report_rejects_empty_path_test() {
  assert unitest.parse_cli_args(["--junit-report", ""])
    == Error("JUnit report path cannot be empty")
}

pub fn parse_json_and_junit_report_together_test() {
  assert unitest.parse_cli_args([
      "--json-report",
      "report.json",
      "--junit-report",
      "junit.xml",
    ])
    == Ok(
      unitest.CliOptions(
        ..default_opts(),
        json_report: option.Some("report.json"),
        junit_report: option.Some("junit.xml"),
      ),
    )
}
