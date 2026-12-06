import gleam/int
import gleam/list
import gleam/option
import gleam/time/duration
import unitest/internal/discovery
import unitest/internal/outcome
import unitest/internal/pool
import unitest/internal/test_failure

fn make_test(name: String) -> discovery.Test {
  discovery.Test(
    module: "my_mod",
    name:,
    tags: [],
    file_path: "test/my_mod.gleam",
    line_span: discovery.LineSpan(1, 5),
  )
}

pub fn init_all_skipped_finishes_without_spawning_test() {
  let t1 = make_test("a_test")
  let t2 = make_test("b_test")
  let #(_state, actions) =
    pool.init(
      [pool.Skip(t1), pool.Skip(t2)],
      workers: 2,
      check_results: False,
      timeout: pool.Timeout(1000),
      now_ms: 10,
    )

  let r1 = outcome.TestResult(t1, outcome.Skipped, duration.milliseconds(0))
  let r2 = outcome.TestResult(t2, outcome.Skipped, duration.milliseconds(0))
  assert actions
    == [
      pool.EmitResult(r1),
      pool.EmitResult(r2),
      pool.Finish(results: [r1, r2], runtime: duration.milliseconds(0)),
    ]
}

pub fn interleaved_skips_preserve_order_at_one_worker_test() {
  let a = make_test("a_test")
  let b = make_test("b_test")
  let c = make_test("c_test")

  let #(s0, a0) =
    pool.init(
      [pool.Run(a), pool.Skip(b), pool.Run(c)],
      workers: 1,
      check_results: False,
      timeout: pool.Timeout(1000),
      now_ms: 100,
    )
  assert a0 == [pool.SpawnWorker(0)]

  let #(s1, a1) = pool.on_worker_ready(s0, 0, 105)
  assert a1
    == [pool.RunTest(0, 0, "my_mod", "a_test", False, pool.Timeout(1000))]

  let #(s2, a2) =
    pool.on_test_finished(
      s1,
      worker_id: 0,
      call_id: 0,
      outcome: outcome.Passed,
      completed_at_ms: 120,
      now_ms: 120,
    )
  let r_a = outcome.TestResult(a, outcome.Passed, duration.milliseconds(15))
  let r_b = outcome.TestResult(b, outcome.Skipped, duration.milliseconds(0))
  assert a2
    == [
      pool.EmitResult(r_a),
      pool.EmitResult(r_b),
      pool.RunTest(0, 1, "my_mod", "c_test", False, pool.Timeout(1000)),
    ]

  let #(_s3, a3) =
    pool.on_test_finished(
      s2,
      worker_id: 0,
      call_id: 1,
      outcome: outcome.Passed,
      completed_at_ms: 130,
      now_ms: 130,
    )
  let r_c = outcome.TestResult(c, outcome.Passed, duration.milliseconds(10))
  assert a3
    == [
      pool.EmitResult(r_c),
      pool.KillWorker(0),
      pool.Finish(results: [r_a, r_b, r_c], runtime: duration.milliseconds(30)),
    ]
}

pub fn many_skips_do_not_overflow_test() {
  let jobs =
    int.range(from: 0, to: 5000, with: [], run: fn(acc, i) {
      [pool.Skip(make_test("skip_" <> int.to_string(i))), ..acc]
    })

  let #(_state, actions) =
    pool.init(
      jobs,
      workers: 1,
      check_results: False,
      timeout: pool.Timeout(1000),
      now_ms: 0,
    )
  assert list.length(actions) == 5001
  assert list.last(actions)
    == Ok(pool.Finish(
      results: list.map(jobs, fn(job) {
        let assert pool.Skip(t) = job
        outcome.TestResult(t, outcome.Skipped, duration.milliseconds(0))
      }),
      runtime: duration.milliseconds(0),
    ))
}

pub fn stale_test_finished_and_timed_out_are_ignored_test() {
  let t1 = make_test("a_test")
  let t2 = make_test("b_test")

  let #(s0, _) =
    pool.init(
      [pool.Run(t1), pool.Run(t2)],
      workers: 1,
      check_results: False,
      timeout: pool.Timeout(60),
      now_ms: 0,
    )
  let #(s1, _) = pool.on_worker_ready(s0, 0, 10)

  // Wrong worker_id and wrong call_id are ignored
  let #(s1b, a_stale1) =
    pool.on_test_finished(
      s1,
      worker_id: 99,
      call_id: 0,
      outcome: outcome.Passed,
      completed_at_ms: 15,
      now_ms: 15,
    )
  assert a_stale1 == []
  let #(s1c, a_stale2) =
    pool.on_test_finished(
      s1b,
      worker_id: 0,
      call_id: 99,
      outcome: outcome.Passed,
      completed_at_ms: 15,
      now_ms: 15,
    )
  assert a_stale2 == []
  let #(s1d, a_stale3) = pool.on_worker_timed_out(s1c, 0, 99, 15)
  assert a_stale3 == []

  // Timeout fires on worker 0 / call 0, kills worker 0, spawns worker 1
  let #(s2, a2) = pool.on_worker_timed_out(s1d, 0, 0, 70)
  let r1 =
    outcome.TestResult(t1, outcome.timeout(60), duration.milliseconds(60))
  assert a2 == [pool.KillWorker(0), pool.EmitResult(r1), pool.SpawnWorker(1)]

  // Late result from dead worker 0 is ignored
  let #(s2b, a_late) =
    pool.on_test_finished(
      s2,
      worker_id: 0,
      call_id: 0,
      outcome: outcome.Passed,
      completed_at_ms: 75,
      now_ms: 75,
    )
  assert a_late == []

  let #(s3, a3) = pool.on_worker_ready(s2b, 1, 80)
  assert a3 == [pool.RunTest(1, 1, "my_mod", "b_test", False, pool.Timeout(60))]

  let #(_s4, a4) =
    pool.on_test_finished(
      s3,
      worker_id: 1,
      call_id: 1,
      outcome: outcome.Passed,
      completed_at_ms: 95,
      now_ms: 95,
    )
  let r2 = outcome.TestResult(t2, outcome.Passed, duration.milliseconds(15))
  assert a4
    == [
      pool.EmitResult(r2),
      pool.KillWorker(1),
      pool.Finish(results: [r1, r2], runtime: duration.milliseconds(95)),
    ]
}

pub fn timeout_tick_and_next_timeout_ms_handle_multiple_workers_test() {
  let t1 = make_test("a_test")
  let t2 = make_test("b_test")

  let #(s0, a0) =
    pool.init(
      [pool.Run(t1), pool.Run(t2)],
      workers: 2,
      check_results: False,
      timeout: pool.Timeout(100),
      now_ms: 0,
    )
  assert a0 == [pool.SpawnWorker(0), pool.SpawnWorker(1)]
  assert pool.next_timeout_ms(s0, 0) == Error(Nil)

  let #(s1, _) = pool.on_worker_ready(s0, 0, 10)
  assert pool.next_timeout_ms(s1, 25) == Ok(85)

  let #(s2, _) = pool.on_worker_ready(s1, 1, 30)
  assert pool.next_timeout_ms(s2, 50) == Ok(60)

  // Tick at 115 expires worker 0 (started at 10) but not worker 1 (started at 30)
  let #(s3, a3) = pool.on_timeout_tick(s2, 115)
  let r1 =
    outcome.TestResult(t1, outcome.timeout(100), duration.milliseconds(105))
  assert a3 == [pool.KillWorker(0), pool.EmitResult(r1)]
  assert pool.next_timeout_ms(s3, 115) == Ok(15)

  let #(_s4, a4) =
    pool.on_test_finished(
      s3,
      worker_id: 1,
      call_id: 1,
      outcome: outcome.Passed,
      completed_at_ms: 120,
      now_ms: 120,
    )
  let r2 = outcome.TestResult(t2, outcome.Passed, duration.milliseconds(90))
  assert a4
    == [
      pool.EmitResult(r2),
      pool.KillWorker(1),
      pool.Finish(results: [r1, r2], runtime: duration.milliseconds(120)),
    ]
}

pub fn busy_crash_emits_crashed_and_spawns_replacement_test() {
  let t1 = make_test("a_test")
  let t2 = make_test("b_test")

  let #(s0, _) =
    pool.init(
      [pool.Run(t1), pool.Run(t2)],
      workers: 1,
      check_results: False,
      timeout: pool.Infinity,
      now_ms: 0,
    )
  assert pool.next_timeout_ms(s0, 0) == Error(Nil)
  let #(s1, _) = pool.on_worker_ready(s0, 0, 10)
  assert pool.next_timeout_ms(s1, 10) == Error(Nil)

  let frame =
    test_failure.StackFrame(
      "my_mod",
      "a_test",
      option.Some(0),
      test_failure.location("test/a.gleam", 3),
    )
  let #(s2, a2) = pool.on_worker_exited(s1, 0, "boom", [frame], 25)
  let r1 =
    outcome.TestResult(
      t1,
      outcome.crashed("boom", [frame]),
      duration.milliseconds(15),
    )
  assert a2 == [pool.EmitResult(r1), pool.SpawnWorker(1)]

  let #(s3, _) = pool.on_worker_ready(s2, 1, 30)
  let #(_s4, a4) =
    pool.on_test_finished(
      s3,
      worker_id: 1,
      call_id: 1,
      outcome: outcome.Passed,
      completed_at_ms: 40,
      now_ms: 40,
    )
  let r2 = outcome.TestResult(t2, outcome.Passed, duration.milliseconds(10))
  assert a4
    == [
      pool.EmitResult(r2),
      pool.KillWorker(1),
      pool.Finish(results: [r1, r2], runtime: duration.milliseconds(40)),
    ]
}

pub fn three_spawn_failures_drain_remaining_jobs_as_errors_test() {
  let t1 = make_test("a_test")
  let t2 = make_test("b_test")
  let t3 = make_test("c_test")

  let #(s0, a0) =
    pool.init(
      [pool.Run(t1), pool.Skip(t2), pool.Run(t3)],
      workers: 1,
      check_results: False,
      timeout: pool.Infinity,
      now_ms: 0,
    )
  assert a0 == [pool.SpawnWorker(0)]

  let #(s1, a1) = pool.on_worker_exited(s0, 0, "crash1", [], 10)
  assert a1 == [pool.SpawnWorker(1)]

  let #(s2, a2) = pool.on_worker_exited(s1, 1, "crash2", [], 20)
  assert a2 == [pool.SpawnWorker(2)]

  let #(_s3, a3) = pool.on_worker_exited(s2, 2, "crash3", [], 30)
  let err = outcome.generic_failure("Worker pool could not continue: crash3")
  let r1 = outcome.TestResult(t1, err, duration.milliseconds(0))
  let r2 = outcome.TestResult(t2, outcome.Skipped, duration.milliseconds(0))
  let r3 = outcome.TestResult(t3, err, duration.milliseconds(0))
  assert a3
    == [
      pool.EmitResult(r1),
      pool.EmitResult(r2),
      pool.EmitResult(r3),
      pool.Finish(results: [r1, r2, r3], runtime: duration.milliseconds(30)),
    ]
}

pub fn on_test_started_resets_duration_start_ms_test() {
  let t1 = make_test("a_test")
  let #(s0, _) =
    pool.init(
      [pool.Run(t1)],
      workers: 1,
      check_results: False,
      timeout: pool.Timeout(100),
      now_ms: 0,
    )
  let #(s1, _) = pool.on_worker_ready(s0, 0, 10)

  let s1b = pool.on_test_started(s1, 99, 0, 50)
  let s1c = pool.on_test_started(s1b, 0, 99, 50)
  let s2 = pool.on_test_started(s1c, 0, 0, 80)

  let #(_s3, actions) =
    pool.on_test_finished(
      s2,
      worker_id: 0,
      call_id: 0,
      outcome: outcome.Passed,
      completed_at_ms: 85,
      now_ms: 85,
    )
  let r1 = outcome.TestResult(t1, outcome.Passed, duration.milliseconds(5))
  assert actions
    == [
      pool.EmitResult(r1),
      pool.KillWorker(0),
      pool.Finish(results: [r1], runtime: duration.milliseconds(85)),
    ]
}

pub fn on_test_finished_uses_completed_at_for_duration_and_now_for_runtime_test() {
  let t1 = make_test("a_test")
  let #(s0, _) =
    pool.init(
      [pool.Run(t1)],
      workers: 1,
      check_results: False,
      timeout: pool.Timeout(1000),
      now_ms: 10,
    )
  let #(s1, _) = pool.on_worker_ready(s0, 0, 20)

  let #(_s2, actions) =
    pool.on_test_finished(
      s1,
      worker_id: 0,
      call_id: 0,
      outcome: outcome.Passed,
      completed_at_ms: 55,
      now_ms: 210,
    )
  let r1 = outcome.TestResult(t1, outcome.Passed, duration.milliseconds(35))
  assert actions
    == [
      pool.EmitResult(r1),
      pool.KillWorker(0),
      pool.Finish(results: [r1], runtime: duration.milliseconds(200)),
    ]
}

pub fn timeout_from_duration_test() {
  assert pool.timeout_from_duration(duration.milliseconds(500))
    == pool.Timeout(500)
  assert pool.timeout_from_duration(duration.milliseconds(0)) == pool.Infinity
  assert pool.timeout_from_duration(duration.milliseconds(-10)) == pool.Infinity
}
