import gleam/int
import gleam/list
import gleam/option
import gleam/time/duration.{type Duration}
import unitest
import unitest/internal/discovery
import unitest/internal/outcome
import unitest/internal/pool
import unitest/internal/test_failure

pub fn sequential_fixture_hang() -> Nil {
  sleep(1000)
}

pub fn sequential_fixture_pass() -> Nil {
  Nil
}

pub fn sequential_fixture_skip() -> Nil {
  Nil
}

pub fn sequential_fixture_error() -> Result(Nil, String) {
  Error("bad")
}

pub fn sequential_fixture_guard_false() -> Nil {
  use <- unitest.guard(False)
  panic as "should have skipped"
}

@external(erlang, "timer", "sleep")
@external(javascript, "../unitest_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "run_plan_sync")
@external(javascript, "../unitest_test_ffi.mjs", "runPlanSync")
fn run_plan_sync(
  plan: List(pool.Job),
  workers: Int,
  check_results: Bool,
  timeout: Duration,
  on_result: fn(outcome.TestResult) -> Nil,
  callback: fn(List(outcome.TestResult), Duration) -> a,
) -> a

type Collector

@external(erlang, "unitest_test_ffi", "new_collector")
@external(javascript, "../unitest_test_ffi.mjs", "newCollector")
fn new_collector() -> Collector

@external(erlang, "unitest_test_ffi", "record_item")
@external(javascript, "../unitest_test_ffi.mjs", "recordItem")
fn record_item(collector: Collector, item: outcome.TestResult) -> Nil

@external(erlang, "unitest_test_ffi", "collected_items")
@external(javascript, "../unitest_test_ffi.mjs", "collectedItems")
fn collected_items(collector: Collector) -> List(outcome.TestResult)

fn test_item(name: String, line: Int) -> discovery.Test {
  discovery.Test(
    module: "integration/sequential_test",
    name:,
    tags: [],
    file_path: "test/integration/sequential_test.gleam",
    line_span: discovery.LineSpan(line, line + 5),
  )
}

fn run_item(name: String) -> pool.Job {
  pool.Run(test_item(name, 1))
}

pub fn real_sequential_run_continues_after_timeout_test() {
  let plan =
    list.map(
      [
        "sequential_fixture_pass",
        "sequential_fixture_pass",
        "sequential_fixture_hang",
        "sequential_fixture_pass",
        "sequential_fixture_pass",
      ],
      run_item,
    )

  use results, runtime <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(100),
    fn(_) { Nil },
  )

  assert duration.to_milliseconds(runtime) >= 0
  assert list.length(results) == 5
  assert list.count(results, fn(r) { r.outcome == outcome.Passed }) == 4
  assert list.count(results, fn(r) { r.outcome != outcome.Passed }) == 1

  let assert [r1, r2, r3, r4, r5] = results
  assert r1.outcome == outcome.Passed
  assert r2.outcome == outcome.Passed
  assert r4.outcome == outcome.Passed
  assert r5.outcome == outcome.Passed
  let assert outcome.Failed(failure) = r3.outcome
  assert failure.kind == test_failure.Timeout(100)
  assert failure.location
    == option.Some(test_failure.SourceLocation(
      file: "test/integration/sequential_test.gleam",
      line: 1,
    ))
}

pub fn interleaved_skips_preserve_plan_order_at_one_worker_test() {
  let a = test_item("sequential_fixture_pass", 18)
  let b = test_item("sequential_fixture_skip", 22)
  let c = test_item("sequential_fixture_pass", 18)
  let plan = [pool.Run(a), pool.Skip(b), pool.Run(c)]
  let collector = new_collector()

  use results, _runtime <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(1000),
    fn(result) { record_item(collector, result) },
  )

  let emitted = collected_items(collector)
  assert list.map(emitted, fn(r) { #(r.item.name, r.outcome) })
    == [
      #("sequential_fixture_pass", outcome.Passed),
      #("sequential_fixture_skip", outcome.Skipped),
      #("sequential_fixture_pass", outcome.Passed),
    ]
  assert results == emitted
}

pub fn check_results_and_guard_skip_test() {
  let err_test = test_item("sequential_fixture_error", 26)
  let guard_test = test_item("sequential_fixture_guard_false", 30)
  let pass_test = test_item("sequential_fixture_pass", 18)
  let plan = [
    pool.Run(err_test),
    pool.Run(guard_test),
    pool.Run(pass_test),
  ]

  use checked_results, _ <- run_plan_sync(
    plan,
    1,
    True,
    duration.milliseconds(1000),
    fn(_) { Nil },
  )
  let assert [r_err, r_guard, r_pass] = checked_results
  let assert outcome.Failed(failure) = r_err.outcome
  assert failure.kind == test_failure.Generic("Test returned Error: \"bad\"")
  assert failure.location
    == option.Some(test_failure.SourceLocation(
      file: "test/integration/sequential_test.gleam",
      line: 26,
    ))
  assert r_guard.outcome == outcome.Skipped
  assert r_pass.outcome == outcome.Passed

  use unchecked_results, _ <- run_plan_sync(
    [pool.Run(err_test)],
    1,
    False,
    duration.milliseconds(1000),
    fn(_) { Nil },
  )
  let assert [r_unchecked] = unchecked_results
  assert r_unchecked.outcome == outcome.Passed
}

pub fn many_skips_does_not_overflow_test() {
  let plan =
    int.range(from: 0, to: 5000, with: [], run: fn(acc, i) {
      [pool.Skip(test_item("skip_" <> int.to_string(i), 1)), ..acc]
    })

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(1000),
    fn(_) { Nil },
  )
  assert list.length(results) == 5000
  assert list.all(results, fn(r) {
    r.outcome == outcome.Skipped && r.duration == duration.milliseconds(0)
  })
}
