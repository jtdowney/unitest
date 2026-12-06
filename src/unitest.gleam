//// Unitest is a drop-in replacement for gleeunit. It runs tests in random
//// order with reproducible seeds and adds parallel workers, per-test timeouts,
//// tagging, runtime guards, CLI filtering, and JSON or JUnit XML reports.
////
//// Replace `gleeunit.main()` in your test entrypoint with `unitest.main()` to
//// use the defaults, or configure options with `defaults()` and `run`:
////
//// ```gleam
//// import gleam/time/duration
//// import unitest
////
//// pub fn main() -> Nil {
////   unitest.defaults()
////   |> unitest.auto_workers
////   |> unitest.timeout(duration.seconds(30))
////   |> unitest.ignored_tags(["slow"])
////   |> unitest.run
//// }
//// ```

import argv
import clip
import clip/arg
import clip/flag
import clip/help
import clip/opt
import envoy
import gleam/bool
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option}
import gleam/order
import gleam/result
import gleam/string
import gleam/time/duration.{type Duration}
import prng/random
import simplifile
import unitest/internal/discovery
import unitest/internal/format
import unitest/internal/json_report
import unitest/internal/junit_report
import unitest/internal/outcome.{type Outcome}
import unitest/internal/pool
import unitest/internal/test_failure.{type TestFailure}

@internal
pub type Workers {
  FixedWorkers(Int)
  AutoWorkers
}

/// Configuration for a test run. Start with `defaults()`, chain any option
/// builders you need, and pass the result to `run`.
pub opaque type Options {
  Options(
    seed: Option(Int),
    ignored_tags: List(String),
    check_results: Bool,
    workers: Workers,
    timeout: Duration,
  )
}

/// Use one parallel worker per available CPU core.
pub fn auto_workers(options: Options) -> Options {
  Options(..options, workers: AutoWorkers)
}

/// Treat `Error(reason)` returns as failures.
pub fn check_results(options: Options, check_results: Bool) -> Options {
  Options(..options, check_results:)
}

/// Returns default options:
///
/// - no fixed seed (random ordering each run)
/// - no ignored tags
/// - 1 worker (sequential execution)
/// - 60 second per-test timeout
/// - `Error(_)` returns not treated as failures
pub fn defaults() -> Options {
  Options(
    seed: option.None,
    ignored_tags: [],
    check_results: False,
    workers: FixedWorkers(1),
    timeout: duration.seconds(60),
  )
}

/// Conditionally skip a test at runtime based on a boolean condition.
///
/// Use with Gleam's `use` syntax. If the condition is `False`, the test
/// is skipped and reported as `S` in the output.
///
/// ## Example
///
/// ```gleam
/// pub fn otp28_feature_test() {
///   use <- unitest.guard(otp_version() >= 28)
///   // test runs only if OTP >= 28
/// }
/// ```
///
/// Multiple guards can be chained:
///
/// ```gleam
/// pub fn linux_otp28_test() {
///   use <- unitest.guard(is_linux())
///   use <- unitest.guard(otp_version() >= 28)
///   // runs only if both conditions are true
/// }
/// ```
pub fn guard(run_if condition: Bool, then next: fn() -> a) -> a {
  bool.lazy_guard(when: !condition, return: skip, otherwise: next)
}

/// Set the tags to skip (reported as `S`).
pub fn ignored_tags(options: Options, tags: List(String)) -> Options {
  Options(..options, ignored_tags: tags)
}

/// Entry point using default options.
///
/// This is a drop-in replacement for `gleeunit.main()`. Call this from your
/// test file's `main` function if you don't need custom options.
pub fn main() -> Nil {
  run(defaults())
}

/// Run tests with the given options.
///
/// Discovers test files, applies CLI filters, shuffles with the
/// selected seed, executes, and prints results.
pub fn run(options: Options) -> Nil {
  let args = argv.load().arguments
  run_with_args(args, options)
}

/// Set a seed for reproducible test ordering.
pub fn seed(options: Options, seed: Int) -> Options {
  Options(..options, seed: option.Some(seed))
}

/// Mark a test with a single tag for filtering or skipping.
///
/// Use with Gleam's `use` syntax at the start of a test function.
/// Tags must be string literals. Discovery reads them from source, ignores
/// non-literal arguments when filtering, and prints a warning.
pub fn tag(_tag: String, next: fn() -> a) -> a {
  next()
}

/// Mark a test with multiple tags for filtering or skipping.
///
/// Use with Gleam's `use` syntax at the start of a test function.
/// Tags must be string literals. Discovery reads them from source, ignores
/// non-literal list elements when filtering, and prints a warning.
pub fn tags(_tags: List(String), next: fn() -> a) -> a {
  next()
}

/// Set the per-test timeout (default 60 seconds). Tests that run past the
/// limit fail with a timeout error instead of hanging; a zero or negative
/// duration disables the timeout.
pub fn timeout(options: Options, timeout: Duration) -> Options {
  Options(..options, timeout:)
}

/// Set the number of parallel workers. Values below 1 are clamped to 1.
pub fn workers(options: Options, count: Int) -> Options {
  Options(..options, workers: FixedWorkers(int.max(1, count)))
}

@internal
pub type CliAction {
  RunWithCliOptions(CliOptions)
  ShowHelp(message: String)
  ShowCliError(message: String)
}

@internal
pub type LocationFilter {
  AllLocations
  OnlyTests(first: #(String, String), rest: List(#(String, String)))
  OnlyFile(path: String)
  OnlyFileAtLine(path: String, line: Int)
}

@internal
pub type Filter {
  Filter(location: LocationFilter, tag: Option(String))
}

@internal
pub type CliOptions {
  CliOptions(
    seed: Option(Int),
    filter: Filter,
    no_color: Bool,
    workers: Option(Workers),
    timeout: Option(Duration),
    trace: Bool,
    slowest: Option(Int),
    json_report: Option(String),
    junit_report: Option(String),
  )
}

@internal
pub fn parse_cli_args(args: List(String)) -> Result(CliOptions, String) {
  let command =
    clip.command({
      use seed <- clip.parameter
      use tests <- clip.parameter
      use tag <- clip.parameter
      use no_color <- clip.parameter
      use workers <- clip.parameter
      use timeout <- clip.parameter
      use trace <- clip.parameter
      use slowest <- clip.parameter
      use json_report <- clip.parameter
      use junit_report <- clip.parameter
      use file <- clip.parameter

      resolve_location(tests, file)
      |> result.map(fn(location) {
        CliOptions(
          seed: option.from_result(seed),
          filter: Filter(location:, tag: option.from_result(tag)),
          no_color:,
          workers: option.from_result(workers),
          timeout: option.from_result(timeout),
          trace:,
          slowest: option.from_result(slowest),
          json_report: option.from_result(json_report),
          junit_report: option.from_result(junit_report),
        )
      })
    })
    |> clip.opt(
      opt.new("seed")
      |> opt.help("Set random seed for reproducible test ordering")
      |> opt.int
      |> opt.optional,
    )
    |> clip.opt_many(
      opt.new("test")
      |> opt.short("t")
      |> opt.help(
        "Run specific test(s) (format: wibble/wobble_test.name_test; repeatable)",
      )
      |> opt.try_map(parse_test_filter),
    )
    |> clip.opt(
      opt.new("tag")
      |> opt.help("Run tests with a specific tag")
      |> opt.optional,
    )
    |> clip.flag(flag.new("no-color") |> flag.help("Disable colored output"))
    |> clip.opt(
      opt.new("workers")
      |> opt.short("j")
      |> opt.help(
        "Run tests in parallel with this many workers (integer or 'auto')",
      )
      |> opt.try_map(parse_workers)
      |> opt.optional,
    )
    |> clip.opt(
      opt.new("timeout")
      |> opt.help("Per-test timeout in milliseconds (0 disables)")
      |> opt.int
      |> opt.try_map(require_minimum(_, 0, "Timeout must be zero or positive"))
      |> opt.map(duration.milliseconds)
      |> opt.optional,
    )
    |> clip.flag(
      flag.new("trace")
      |> flag.short("v")
      |> flag.help("Print each test as it finishes"),
    )
    |> clip.opt(
      opt.new("slowest")
      |> opt.help("Print the N slowest tests in the summary")
      |> opt.int
      |> opt.try_map(require_minimum(_, 1, "Slowest count must be positive"))
      |> opt.optional,
    )
    |> clip.opt(
      opt.new("json-report")
      |> opt.help("Write JSON test report to a file")
      |> opt.try_map(parse_report_path(_, "JSON"))
      |> opt.optional,
    )
    |> clip.opt(
      opt.new("junit-report")
      |> opt.help("Write JUnit XML test report to a file")
      |> opt.try_map(parse_report_path(_, "JUnit"))
      |> opt.optional,
    )
    |> clip.arg(
      arg.new("file")
      |> arg.help(
        "Run tests in a specific file (optionally with line number, e.g., file.gleam:10)",
      )
      |> arg.try_map(parse_file_filter)
      |> arg.optional,
    )

  use #(cli_opts_result, rest) <- result.try(
    command
    |> clip.help(help.simple(
      "unitest",
      "Test runner with random ordering, tagging, and CLI filtering",
    ))
    |> clip.parse(args),
  )

  use <- bool.lazy_guard(when: rest != [], return: fn() {
    Error("Unexpected arguments: " <> string.join(rest, " "))
  })

  cli_opts_result
}

fn parse_report_path(path: String, label: String) -> Result(String, String) {
  case path {
    "" -> Error(label <> " report path cannot be empty")
    _ -> Ok(path)
  }
}

fn parse_workers(raw: String) -> Result(Workers, String) {
  case raw {
    "auto" -> Ok(AutoWorkers)
    _ ->
      case int.parse(raw) {
        Ok(n) if n < 1 -> Error("Workers must be positive")
        Ok(n) -> Ok(FixedWorkers(n))
        Error(Nil) ->
          Error(
            "Invalid --workers value: '"
            <> raw
            <> "'. Expected a positive integer or 'auto'",
          )
      }
  }
}

@internal
pub fn resolve_workers(
  cli cli_workers: Option(Workers),
  option option_workers: Workers,
  detected detected_workers: Int,
) -> Int {
  case option.unwrap(cli_workers, option_workers) {
    FixedWorkers(n) -> int.max(1, n)
    AutoWorkers -> int.max(1, detected_workers)
  }
}

fn require_minimum(
  value: Int,
  minimum: Int,
  message: String,
) -> Result(Int, String) {
  case value < minimum {
    True -> Error(message)
    False -> Ok(value)
  }
}

fn resolve_location(
  tests: List(#(String, String)),
  file: Result(LocationFilter, Nil),
) -> Result(LocationFilter, String) {
  case list.unique(tests), file {
    [_, ..], Ok(_) -> Error("Cannot combine --test with a file filter")
    [first, ..rest], Error(Nil) -> Ok(OnlyTests(first:, rest:))
    [], Ok(location) -> Ok(location)
    [], Error(Nil) -> Ok(AllLocations)
  }
}

fn parse_test_filter(test_str: String) -> Result(#(String, String), String) {
  case string.split_once(test_str, ".") {
    Ok(#(module, name)) if module != "" && name != "" -> Ok(#(module, name))
    _ ->
      Error(
        "Invalid --test format: '"
        <> test_str
        <> "'. Expected: module/path.function_name",
      )
  }
}

fn parse_file_filter(file_str: String) -> Result(LocationFilter, String) {
  let path = string.replace(file_str, "\\", "/")
  case list.reverse(string.split(path, ":")) {
    [line_str, first, ..rest] ->
      case string.contains(line_str, "/") {
        True -> Ok(OnlyFile(path:))
        False -> {
          let path = string.join(list.reverse([first, ..rest]), ":")
          case int.parse(line_str) {
            Ok(line) if line > 0 -> Ok(OnlyFileAtLine(path:, line:))
            Ok(_) ->
              Error(
                "Line number must be positive in file filter: '"
                <> line_str
                <> "'",
              )
            Error(_) ->
              Error("Invalid line number in file filter: '" <> line_str <> "'")
          }
        }
      }
    _ -> Ok(OnlyFile(path:))
  }
}

@internal
pub fn resolve_cli_action(args: List(String)) -> CliAction {
  case parse_cli_args(args) {
    Ok(cli_opts) -> RunWithCliOptions(cli_opts)
    Error(message) ->
      case parse_cli_args(["--help"]) == Error(message) {
        True -> ShowHelp(message)
        False -> ShowCliError(message)
      }
  }
}

@internal
pub type FailureRecord {
  FailureRecord(item: discovery.Test, error: TestFailure, duration: Duration)
}

@internal
pub type Report {
  Report(
    passed: Int,
    failed: Int,
    skipped: Int,
    failures: List(FailureRecord),
    slowest: List(outcome.TestResult),
    seed: Int,
    runtime: Duration,
  )
}

/// Failures from crashes, timeouts, and decode fallbacks carry no source
/// location. Fall back to the test function's own location from discovery.
@internal
pub fn ensure_location(result: outcome.TestResult) -> outcome.TestResult {
  case result.outcome {
    outcome.Failed(test_failure.TestFailure(location: option.None, ..) as error) ->
      outcome.TestResult(
        ..result,
        outcome: outcome.Failed(
          test_failure.TestFailure(
            ..error,
            location: test_failure.location(
              result.item.file_path,
              result.item.line_span.start_line,
            ),
          ),
        ),
      )
    outcome.Failed(_) | outcome.Passed | outcome.Skipped -> result
  }
}

@internal
pub fn summarize_results(
  results: List(outcome.TestResult),
  seed seed: Int,
  runtime runtime: Duration,
  slowest slowest: Option(Int),
) -> Report {
  let #(passed, failed, skipped, failures_rev) =
    list.fold(results, #(0, 0, 0, []), fn(acc, r: outcome.TestResult) {
      let #(p, f, s, fails) = acc
      case r.outcome {
        outcome.Passed -> #(p + 1, f, s, fails)
        outcome.Skipped -> #(p, f, s + 1, fails)
        outcome.Failed(error) -> {
          let record = FailureRecord(item: r.item, error:, duration: r.duration)
          #(p, f + 1, s, [record, ..fails])
        }
      }
    })
  Report(
    passed:,
    failed:,
    skipped:,
    failures: list.reverse(failures_rev),
    slowest: select_slowest(results, slowest),
    seed:,
    runtime:,
  )
}

@internal
pub fn execute_plan(
  plan: List(pool.Job),
  workers workers: Int,
  check_results check_results: Bool,
  timeout timeout: Duration,
  on_result on_result: fn(outcome.TestResult) -> Nil,
  on_done on_done: fn(List(outcome.TestResult), Duration) -> Nil,
) -> Nil {
  ffi_execute_pool(
    plan,
    workers,
    check_results,
    pool.timeout_from_duration(timeout),
    fn(result) { on_result(ensure_location(result)) },
    fn(results, runtime) {
      on_done(list.map(results, ensure_location), runtime)
    },
  )
}

@internal
pub fn exit_code(report: Report) -> Int {
  case report.failed > 0 {
    True -> 1
    False -> 0
  }
}

@internal
pub fn outcome_char(outcome: Outcome, use_color: Bool) -> String {
  case outcome {
    outcome.Passed -> format.maybe_color(".", use_color, format.green)
    outcome.Failed(_) -> format.maybe_color("F", use_color, format.red)
    outcome.Skipped -> format.maybe_color("S", use_color, format.yellow)
  }
}

@internal
pub fn format_trace_line(
  result: outcome.TestResult,
  use_color: Bool,
) -> String {
  let label = case result.outcome {
    outcome.Passed -> format.maybe_color("PASS", use_color, format.green)
    outcome.Failed(_) -> format.maybe_color("FAIL", use_color, format.red)
    outcome.Skipped -> format.maybe_color("SKIP", use_color, format.yellow)
  }
  let name = result.item.module <> "." <> result.item.name
  case result.outcome {
    outcome.Skipped -> label <> "  " <> name
    outcome.Passed | outcome.Failed(_) -> {
      let formatted_duration =
        format.maybe_color(
          "(" <> format.duration(result.duration) <> ")",
          use_color,
          format.dim,
        )
      label <> "  " <> name <> " " <> formatted_duration
    }
  }
}

@internal
pub fn select_slowest(
  results: List(outcome.TestResult),
  count: Option(Int),
) -> List(outcome.TestResult) {
  case count {
    option.None -> []
    option.Some(n) ->
      results
      |> list.filter(fn(r) { r.outcome != outcome.Skipped })
      |> list.sort(compare_slowest)
      |> list.take(n)
  }
}

fn compare_slowest(
  a: outcome.TestResult,
  b: outcome.TestResult,
) -> order.Order {
  duration.compare(b.duration, a.duration)
  |> order.lazy_break_tie(fn() { string.compare(a.item.module, b.item.module) })
  |> order.lazy_break_tie(fn() { string.compare(a.item.name, b.item.name) })
}

@internal
pub fn plan(
  tests: List(discovery.Test),
  cli_opts: CliOptions,
  ignored_tags: List(String),
) -> Result(List(pool.Job), String) {
  let jobs =
    tests
    |> list.filter(should_include(_, cli_opts.filter))
    |> list.map(to_plan_item(_, cli_opts.filter, ignored_tags))

  let unmatched = case cli_opts.filter.location {
    OnlyTests(first:, rest:) -> {
      let matched =
        list.map(jobs, fn(job) {
          case job {
            pool.Run(t) | pool.Skip(t) -> #(t.module, t.name)
          }
        })
      list.filter([first, ..rest], fn(target) {
        !list.contains(matched, target)
      })
    }
    AllLocations | OnlyFile(_) | OnlyFileAtLine(_, _) -> []
  }

  case unmatched, jobs {
    [first, ..rest], _ ->
      Error(no_match_message(
        Filter(..cli_opts.filter, location: OnlyTests(first:, rest:)),
      ))
    [], [] -> Error(no_match_message(cli_opts.filter))
    [], [_, ..] -> Ok(jobs)
  }
}

fn should_include(t: discovery.Test, filter: Filter) -> Bool {
  let location_match = case filter.location {
    AllLocations -> True
    OnlyTests(first:, rest:) ->
      list.contains([first, ..rest], #(t.module, t.name))
    OnlyFile(path) -> path_matches(t.file_path, path)
    OnlyFileAtLine(path, line) ->
      path_matches(t.file_path, path)
      && line >= t.line_span.start_line
      && line <= t.line_span.end_line
  }

  let tag_match = case filter.tag {
    option.None -> True
    option.Some(tag) -> list.contains(t.tags, tag)
  }

  location_match && tag_match
}

fn path_matches(test_path: String, filter_path: String) -> Bool {
  test_path == filter_path
  || string.ends_with(test_path, "/" <> filter_path)
  || case simplifile.resolve(filter_path), simplifile.resolve(test_path) {
    Ok(resolved_filter), Ok(resolved_test) -> resolved_filter == resolved_test
    _, _ -> False
  }
}

fn to_plan_item(
  test_: discovery.Test,
  filter: Filter,
  ignored_tags: List(String),
) -> pool.Job {
  let has_ignored_tag =
    list.any(test_.tags, fn(tag) { list.contains(ignored_tags, tag) })

  let should_skip = case filter.tag, filter.location {
    option.Some(_), _
    | option.None, OnlyTests(..)
    | option.None, OnlyFileAtLine(_, _)
    -> False
    option.None, AllLocations | option.None, OnlyFile(_) -> has_ignored_tag
  }

  case should_skip {
    True -> pool.Skip(test_)
    False -> pool.Run(test_)
  }
}

@internal
pub fn render_summary(report: Report, use_color: Bool) -> String {
  let slowest_section = case report.slowest {
    [] -> ""
    slowest -> render_slowest(slowest) <> "\n"
  }
  let failures_text = case report.failed {
    0 -> "no failures"
    1 -> "1 failure"
    _ -> int.to_string(report.failed) <> " failures"
  }
  let status_color = case report.failed {
    0 -> format.green
    _ -> format.red
  }
  let status_line =
    format.maybe_color(
      int.to_string(report.passed) <> " passed, " <> failures_text,
      use_color,
      status_color,
    )
  let skipped_line = case report.skipped {
    0 -> ""
    skipped ->
      format.maybe_color(
        ", " <> int.to_string(skipped) <> " skipped",
        use_color,
        format.yellow,
      )
  }
  let seed_line = "Seed: " <> int.to_string(report.seed)
  let time_line = "Finished in " <> format.duration(report.runtime)

  let failure_details = case report.failures {
    [] -> ""
    failures -> "\n\nFailures:\n" <> render_failures(failures, use_color)
  }

  [
    slowest_section,
    status_line <> skipped_line,
    time_line,
    seed_line,
    failure_details,
  ]
  |> format.join_present("\n")
}

fn render_slowest(slowest: List(outcome.TestResult)) -> String {
  let header = case list.length(slowest) {
    1 -> "Slowest 1 test:"
    n -> "Slowest " <> int.to_string(n) <> " tests:"
  }
  let entries =
    list.map(slowest, fn(r) {
      #(format.duration(r.duration), r.item.module <> "." <> r.item.name)
    })
  let max_width =
    list.fold(entries, 0, fn(acc, entry) {
      int.max(acc, string.length(entry.0))
    })
  let rows =
    list.map(entries, fn(entry) {
      let #(duration, name) = entry
      "  "
      <> string.pad_start(duration, to: max_width, with: " ")
      <> "  "
      <> name
    })
  string.join([header, ..rows], "\n")
}

fn render_failures(failures: List(FailureRecord), use_color: Bool) -> String {
  failures
  |> list.index_map(fn(failure, index) {
    let source = case failure.error.location, failure.error.kind {
      option.Some(test_failure.SourceLocation(file:, ..)),
        test_failure.Assert(span: option.Some(span), ..)
      | option.Some(test_failure.SourceLocation(file:, ..)),
        test_failure.LetAssert(span: option.Some(span), ..)
      ->
        test_failure.extract_snippet(file, span)
        |> option.from_result
      _, _ -> option.None
    }

    test_failure.format_failure(
      index: index + 1,
      module: failure.item.module,
      name: failure.item.name,
      duration: failure.duration,
      error: failure.error,
      source:,
      use_color:,
    )
  })
  |> string.join("\n\n")
}

fn run_with_args(args: List(String), options: Options) -> Nil {
  case resolve_cli_action(args) {
    RunWithCliOptions(cli_opts) -> run_with_cli_opts(cli_opts, options)
    ShowHelp(message) -> io.println(message)
    ShowCliError(message) -> {
      io.println_error(message)
      halt(1)
    }
  }
}

fn run_with_cli_opts(cli_opts: CliOptions, options: Options) -> Nil {
  let use_color = resolve_color(cli_opts.no_color, envoy.get("NO_COLOR"))

  [cli_opts.json_report, cli_opts.junit_report]
  |> option.values
  |> list.each(simplifile.delete_file)

  case discovery.from_fs() {
    Error(error) -> {
      io.println_error(discovery.format_error(error))
      halt(1)
    }
    Ok(discovered) -> {
      case discovered.tag_warnings {
        [] -> Nil
        warnings ->
          io.println_error(
            "Warning: non-literal tags are ignored by tag filtering:\n"
            <> format.indented_lines(warnings),
          )
      }

      run_discovered(cli_opts, options, use_color, discovered.tests)
    }
  }
}

@internal
pub fn resolve_color(
  cli_no_color: Bool,
  no_color_env: Result(String, Nil),
) -> Bool {
  case cli_no_color, no_color_env {
    True, _ -> False
    False, Ok(value) -> value == ""
    False, Error(Nil) -> True
  }
}

fn run_discovered(
  cli_opts: CliOptions,
  options: Options,
  use_color: Bool,
  tests: List(discovery.Test),
) -> Nil {
  let chosen_seed =
    option.or(cli_opts.seed, options.seed)
    |> option.lazy_unwrap(fn() { int.random(2_147_483_647) })

  let unfiltered = cli_opts.filter == Filter(AllLocations, option.None)
  use <- bool.lazy_guard(when: unfiltered && list.is_empty(tests), return: fn() {
    io.println_error("Warning: no tests found in test/")
    halt(write_reports(cli_opts, [], chosen_seed, duration.milliseconds(0), 0))
  })

  let sorted = list.sort(tests, discovery.compare)
  let seed = random.new_seed(chosen_seed)
  let #(shuffled, _) = random.step(random.shuffle(sorted), seed)

  case plan(shuffled, cli_opts, options.ignored_tags) {
    Error(message) -> {
      io.println_error(message)
      halt(1)
    }
    Ok(plan) -> {
      let workers =
        resolve_workers(
          cli: cli_opts.workers,
          option: options.workers,
          detected: default_workers(),
        )
      let timeout = option.unwrap(cli_opts.timeout, options.timeout)

      let on_result = case cli_opts.trace {
        True -> fn(result: outcome.TestResult) {
          io.println(format_trace_line(result, use_color))
        }
        False -> fn(result: outcome.TestResult) {
          io.print(outcome_char(result.outcome, use_color))
        }
      }

      let on_done = fn(results: List(outcome.TestResult), runtime: Duration) {
        let report =
          summarize_results(
            results,
            seed: chosen_seed,
            runtime:,
            slowest: cli_opts.slowest,
          )
        let summary = render_summary(report, use_color)
        let prefix = case cli_opts.trace {
          True -> "\n"
          False -> "\n\n"
        }
        io.println(prefix <> summary)
        let code =
          write_reports(
            cli_opts,
            results,
            chosen_seed,
            runtime,
            exit_code(report),
          )
        halt(code)
      }

      execute_plan(
        plan,
        workers:,
        check_results: options.check_results,
        timeout:,
        on_result:,
        on_done:,
      )
    }
  }
}

@internal
pub fn write_report_file(
  label: String,
  path: String,
  content: String,
) -> Result(Nil, String) {
  simplifile.write(to: path, contents: content <> "\n")
  |> result.map_error(fn(err) {
    "Error: Could not write "
    <> label
    <> " report to "
    <> path
    <> ": "
    <> simplifile.describe_error(err)
  })
}

fn write_reports(
  cli_opts: CliOptions,
  results: List(outcome.TestResult),
  seed: Int,
  runtime: Duration,
  base_exit: Int,
) -> Int {
  let json_ok =
    write_optional_report(cli_opts.json_report, fn(path) {
      write_report_file(
        "JSON",
        path,
        json_report.encode(results, seed:, runtime:),
      )
    })
  let junit_ok =
    write_optional_report(cli_opts.junit_report, fn(path) {
      write_report_file("JUnit", path, junit_report.encode(results, runtime:))
    })
  case json_ok && junit_ok {
    True -> base_exit
    False -> 1
  }
}

fn write_optional_report(
  maybe_path: Option(String),
  write: fn(String) -> Result(Nil, String),
) -> Bool {
  case maybe_path {
    option.None -> True
    option.Some(path) ->
      case write(path) {
        Ok(Nil) -> True
        Error(message) -> {
          io.println_error(message)
          False
        }
      }
  }
}

@internal
pub fn parse_package_name(content: String) -> Result(String, Nil) {
  string.split(content, "\n")
  |> list.find_map(fn(line) {
    use #(key, value) <- result.try(string.split_once(line, "="))
    use <- bool.guard(when: string.trim(key) != "name", return: Error(Nil))
    case string.split(value, "\"") {
      [_, name, _, ..] if name != "" -> Ok(name)
      _ -> Error(Nil)
    }
  })
}

@internal
pub fn resolve_package_name(toml_path: String) -> Result(String, String) {
  case simplifile.read(toml_path) {
    Error(_) -> Error("Error: Could not read gleam.toml")
    Ok(content) ->
      parse_package_name(content)
      |> result.replace_error("Error: Could not find 'name' in gleam.toml")
  }
}

@internal
pub fn no_match_message(filter: Filter) -> String {
  case filter.location {
    OnlyTests(first:, rest: [second, ..more]) -> {
      let names =
        [first, second, ..more]
        |> list.map(fn(target) { target.0 <> "." <> target.1 })
        |> string.join(", ")
      case filter.tag {
        option.None -> "No tests matched: " <> names
        option.Some(tag) ->
          "No tests matched: " <> names <> " (with tag " <> tag <> ")"
      }
    }
    AllLocations
    | OnlyTests(rest: [], ..)
    | OnlyFile(_)
    | OnlyFileAtLine(_, _) -> {
      let tag_part = case filter.tag {
        option.None -> ""
        option.Some(tag) -> "tag " <> tag
      }
      "No tests matched "
      <> format.join_present(
        [describe_location(filter.location), tag_part],
        " and ",
      )
    }
  }
}

fn describe_location(location: LocationFilter) -> String {
  case location {
    AllLocations | OnlyTests(rest: [_, ..], ..) -> ""
    OnlyTests(first: #(module, name), rest: []) ->
      "test " <> module <> "." <> name
    OnlyFile(path:) -> "file " <> path
    OnlyFileAtLine(path:, line:) ->
      "file " <> path <> ":" <> int.to_string(line)
  }
}

@external(erlang, "unitest_ffi", "default_workers")
@external(javascript, "node:os", "availableParallelism")
@internal
pub fn default_workers() -> Int

@external(erlang, "unitest_ffi", "execute_pool")
@external(javascript, "./unitest_ffi.mjs", "executePool")
fn ffi_execute_pool(
  jobs: List(pool.Job),
  workers: Int,
  check_results: Bool,
  timeout: pool.Timeout,
  on_result: fn(outcome.TestResult) -> Nil,
  on_done: fn(List(outcome.TestResult), Duration) -> Nil,
) -> Nil

@external(erlang, "erlang", "halt")
@external(javascript, "./unitest_ffi.mjs", "halt")
fn halt(code: Int) -> Nil

@external(erlang, "unitest_ffi", "skip")
@external(javascript, "./unitest_ffi.mjs", "skip")
fn skip() -> a
