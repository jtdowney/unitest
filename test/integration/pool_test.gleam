import gleam/list
import gleam/option
import gleam/string
import gleam/time/duration.{type Duration}
import unitest/internal/discovery
import unitest/internal/outcome
import unitest/internal/pool
import unitest/internal/test_failure

pub fn pool_fixture_pass() -> Nil {
  Nil
}

pub fn pool_fixture_pass_two() -> Nil {
  Nil
}

pub fn pool_fixture_exit_worker() -> Nil {
  exit_worker()
}

pub fn pool_fixture_off_main_thread() -> Nil {
  assert !is_main_thread()
}

pub fn pool_fixture_mutate_after_timeout() -> Nil {
  remember_later("unitest_pool_leak", 150)
}

pub fn pool_fixture_expect_clean() -> Nil {
  expect_clean_after("unitest_pool_leak", 60)
}

pub fn pool_fixture_concurrent_w1() -> Nil {
  enter_concurrent_fixture("w1", 80)
}

pub fn pool_fixture_concurrent_w2() -> Nil {
  enter_concurrent_fixture("w2", 80)
}

pub fn pool_fixture_busy_spin() -> Nil {
  busy_spin(500)
}

pub fn pool_fixture_sleep_100() -> Nil {
  sleep(100)
}

pub fn pool_fixture_sleep_35() -> Nil {
  sleep(35)
}

pub fn pool_fixture_late_linked_crash() -> Nil {
  spawn_late_crash(30)
}

pub fn pool_fixture_blocking_sync_sleep() -> Nil {
  blocking_sync_sleep(800)
}

@external(erlang, "unitest_test_ffi", "exit_worker")
@external(javascript, "../unitest_test_ffi.mjs", "exitWorker")
fn exit_worker() -> Nil

@external(erlang, "unitest_test_ffi", "is_main_thread")
@external(javascript, "../unitest_test_ffi.mjs", "isMainThread")
fn is_main_thread() -> Bool

@external(erlang, "unitest_test_ffi", "remember_later")
@external(javascript, "../unitest_test_ffi.mjs", "rememberLater")
fn remember_later(key: String, ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "expect_clean_after")
@external(javascript, "../unitest_test_ffi.mjs", "expectCleanAfter")
fn expect_clean_after(key: String, ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "reset_concurrency_tracker")
@external(javascript, "../unitest_test_ffi.mjs", "resetConcurrencyTracker")
fn reset_concurrency_tracker(key: String) -> Nil

@external(erlang, "unitest_test_ffi", "enter_concurrent_fixture")
@external(javascript, "../unitest_test_ffi.mjs", "enterConcurrentFixture")
fn enter_concurrent_fixture(key: String, sleep_ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "max_observed_concurrency")
@external(javascript, "../unitest_test_ffi.mjs", "maxObservedConcurrency")
fn max_observed_concurrency(key: String) -> Int

@external(erlang, "unitest_test_ffi", "busy_spin")
@external(javascript, "../unitest_test_ffi.mjs", "busySpin")
fn busy_spin(ms: Int) -> Nil

@external(erlang, "timer", "sleep")
@external(javascript, "../unitest_test_ffi.mjs", "sleep")
fn sleep(ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "schedule_stale_messages")
@external(javascript, "../unitest_test_ffi.mjs", "scheduleStaleMessages")
fn schedule_stale_messages() -> Nil

@external(erlang, "unitest_test_ffi", "spawn_late_crash")
@external(javascript, "../unitest_test_ffi.mjs", "spawnLateCrash")
fn spawn_late_crash(ms: Int) -> Nil

@external(erlang, "unitest_test_ffi", "blocking_sync_sleep")
@external(javascript, "../unitest_test_ffi.mjs", "blockingSyncSleep")
fn blocking_sync_sleep(ms: Int) -> Nil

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

fn fixture(name: String) -> discovery.Test {
  discovery.Test(
    module: "integration/pool_test",
    name:,
    tags: [],
    file_path: "test/integration/pool_test.gleam",
    line_span: discovery.LineSpan(1, 1000),
  )
}

pub fn real_pool_produces_valid_durations_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_pass")),
    pool.Run(fixture("pool_fixture_pass_two")),
  ]

  use results, runtime <- run_plan_sync(
    plan,
    2,
    False,
    duration.milliseconds(0),
    fn(_) { Nil },
  )

  assert duration.to_milliseconds(runtime) >= 0
  assert list.length(results) == 2
  assert list.all(results, fn(result) {
    duration.to_milliseconds(result.duration) >= 0
  })
}

pub fn real_pool_keeps_running_in_workers_after_crashes_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_exit_worker")),
    pool.Run(fixture("pool_fixture_exit_worker")),
    pool.Run(fixture("pool_fixture_exit_worker")),
    pool.Run(fixture("pool_fixture_off_main_thread")),
  ]

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(0),
    fn(_) { Nil },
  )

  let outcomes =
    list.map(results, fn(result) {
      #(result.item.name, result.outcome == outcome.Passed)
    })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  assert outcomes
    == [
      #("pool_fixture_exit_worker", False),
      #("pool_fixture_exit_worker", False),
      #("pool_fixture_exit_worker", False),
      #("pool_fixture_off_main_thread", True),
    ]
}

pub fn real_pool_isolates_tests_from_timed_out_test_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_mutate_after_timeout")),
    pool.Run(fixture("pool_fixture_expect_clean")),
  ]

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(120),
    fn(_) { Nil },
  )

  let outcomes =
    list.map(results, fn(result) {
      #(result.item.name, result.outcome == outcome.Passed)
    })
    |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  assert outcomes
    == [
      #("pool_fixture_expect_clean", True),
      #("pool_fixture_mutate_after_timeout", False),
    ]
}

pub fn workers_one_serializes_same_module_tests_test() {
  reset_concurrency_tracker("w1")
  let plan =
    list.repeat(pool.Run(fixture("pool_fixture_concurrent_w1")), times: 4)

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(5000),
    fn(_) { Nil },
  )

  assert list.length(results) == 4
  assert list.all(results, fn(r) { r.outcome == outcome.Passed })
  assert max_observed_concurrency("w1") == 1
}

pub fn workers_two_runs_two_concurrently_test() {
  reset_concurrency_tracker("w2")
  let plan =
    list.repeat(pool.Run(fixture("pool_fixture_concurrent_w2")), times: 4)

  use results, _ <- run_plan_sync(
    plan,
    2,
    False,
    duration.milliseconds(5000),
    fn(_) { Nil },
  )

  assert list.length(results) == 4
  assert list.all(results, fn(r) { r.outcome == outcome.Passed })
  assert max_observed_concurrency("w2") == 2
}

pub fn sync_cpu_hang_times_out_and_recovers_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_busy_spin")),
    pool.Run(fixture("pool_fixture_off_main_thread")),
  ]

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(80),
    fn(_) { Nil },
  )

  let assert [r_hang, r_next] = results
  let assert outcome.Failed(failure) = r_hang.outcome
  assert failure.kind == test_failure.Timeout(80)
  assert failure.location
    == option.Some(test_failure.SourceLocation(
      file: "test/integration/pool_test.gleam",
      line: 1,
    ))
  assert r_next.outcome == outcome.Passed
}

pub fn all_skipped_plan_completes_without_workers_test() {
  let plan = [
    pool.Skip(fixture("pool_fixture_pass")),
    pool.Skip(fixture("pool_fixture_pass_two")),
  ]
  let collector = new_collector()

  use results, runtime <- run_plan_sync(
    plan,
    2,
    False,
    duration.milliseconds(1000),
    fn(result) { record_item(collector, result) },
  )

  let emitted = collected_items(collector)
  assert duration.to_milliseconds(runtime) >= 0
  assert list.length(emitted) == 2
  assert list.length(results) == 2
  assert list.all(results, fn(r) {
    r.outcome == outcome.Skipped && r.duration == duration.milliseconds(0)
  })
  assert emitted == results
}

pub fn queued_results_respect_completion_deadlines_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_pass")),
    pool.Run(fixture("pool_fixture_sleep_35")),
    pool.Run(fixture("pool_fixture_sleep_100")),
  ]
  let report = fn(result: outcome.TestResult) {
    case result.item.name {
      "pool_fixture_pass" -> sleep(200)
      _ -> Nil
    }
  }

  use results, _ <- run_plan_sync(
    plan,
    3,
    False,
    duration.milliseconds(70),
    report,
  )

  let assert [first, on_time, late] = results
  assert first.outcome == outcome.Passed
  assert on_time.outcome == outcome.Passed
  let assert outcome.Failed(failure) = late.outcome
  assert failure.kind == test_failure.Timeout(70)
}

pub fn stale_outcome_after_timeout_is_ignored_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_sleep_100")),
    pool.Run(fixture("pool_fixture_sleep_35")),
    pool.Run(fixture("pool_fixture_sleep_35")),
    pool.Run(fixture("pool_fixture_sleep_35")),
  ]
  let collector = new_collector()
  schedule_stale_messages()

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(60),
    fn(result) { record_item(collector, result) },
  )

  let emitted = collected_items(collector)
  assert list.length(emitted) == 4
  assert list.length(results) == 4
  let assert [r1, r2, r3, r4] = results
  let assert outcome.Failed(failure) = r1.outcome
  assert failure.kind == test_failure.Timeout(60)
  assert r2.outcome == outcome.Passed
  assert r3.outcome == outcome.Passed
  assert r4.outcome == outcome.Passed
}

pub fn late_linked_crash_does_not_fail_next_test_test() {
  let plan = [
    pool.Run(fixture("pool_fixture_late_linked_crash")),
    pool.Run(fixture("pool_fixture_sleep_100")),
  ]

  use results, _ <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(0),
    fn(_) { Nil },
  )

  assert list.length(results) == 2
  assert list.all(results, fn(r) { r.outcome == outcome.Passed })
}

pub fn blocking_sync_call_finishes_pool_without_waiting_for_syscall_test() {
  let plan = [pool.Run(fixture("pool_fixture_blocking_sync_sleep"))]

  use results, runtime <- run_plan_sync(
    plan,
    1,
    False,
    duration.milliseconds(100),
    fn(_) { Nil },
  )

  assert duration.to_milliseconds(runtime) < 600
  let assert [r] = results
  let assert outcome.Failed(failure) = r.outcome
  assert failure.kind == test_failure.Timeout(100)
}
