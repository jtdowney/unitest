import gleam/bool
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/result
import gleam/time/duration.{type Duration}
import unitest/internal/discovery
import unitest/internal/outcome.{type Outcome}
import unitest/internal/test_failure

const max_worker_failures = 3

pub type Timeout {
  Infinity
  Timeout(ms: Int)
}

pub fn timeout_from_duration(value: Duration) -> Timeout {
  case duration.to_milliseconds(value) {
    ms if ms > 0 -> Timeout(ms:)
    _ -> Infinity
  }
}

pub type Job {
  Run(discovery.Test)
  Skip(discovery.Test)
}

pub type Action {
  EmitResult(outcome.TestResult)
  SpawnWorker(worker_id: Int)
  RunTest(
    worker_id: Int,
    call_id: Int,
    module: String,
    name: String,
    check_results: Bool,
    timeout: Timeout,
  )
  KillWorker(worker_id: Int)
  Finish(results: List(outcome.TestResult), runtime: Duration)
}

type BusyEntry {
  BusyEntry(call_id: Int, item: discovery.Test, start_ms: Int)
}

pub opaque type State {
  State(
    queue: List(Job),
    remaining_runnable: Int,
    limit: Int,
    idle: List(Int),
    spawning: List(Int),
    busy: Dict(Int, BusyEntry),
    next_worker_id: Int,
    next_call_id: Int,
    worker_failures: Int,
    results_rev: List(outcome.TestResult),
    check_results: Bool,
    timeout: Timeout,
    start_ms: Int,
    finished: Bool,
  )
}

pub fn init(
  jobs: List(Job),
  workers workers: Int,
  check_results check_results: Bool,
  timeout timeout: Timeout,
  now_ms now_ms: Int,
) -> #(State, List(Action)) {
  let remaining_runnable =
    list.count(jobs, fn(job) {
      case job {
        Run(_) -> True
        Skip(_) -> False
      }
    })
  let state =
    State(
      queue: jobs,
      remaining_runnable:,
      limit: int.max(1, workers),
      idle: [],
      spawning: [],
      busy: dict.new(),
      next_worker_id: 0,
      next_call_id: 0,
      worker_failures: 0,
      results_rev: [],
      check_results:,
      timeout:,
      start_ms: now_ms,
      finished: False,
    )
  pump(state, now_ms, [])
}

pub fn for_each_action(
  actions: List(Action),
  emit emit: fn(outcome.TestResult) -> Nil,
  spawn spawn: fn(Int) -> Nil,
  run run: fn(Int, Int, String, String, Bool, Timeout) -> Nil,
  kill kill: fn(Int) -> Nil,
  finish finish: fn(List(outcome.TestResult), Duration) -> Nil,
) -> Nil {
  list.each(actions, fn(action) {
    case action {
      EmitResult(result) -> emit(result)
      SpawnWorker(worker_id) -> spawn(worker_id)
      RunTest(worker_id, call_id, module, name, check_results, timeout) ->
        run(worker_id, call_id, module, name, check_results, timeout)
      KillWorker(worker_id) -> kill(worker_id)
      Finish(results, runtime) -> finish(results, runtime)
    }
  })
}

pub fn on_worker_ready(
  state: State,
  worker_id: Int,
  now_ms: Int,
) -> #(State, List(Action)) {
  use <- bool.guard(
    when: state.finished || !list.contains(state.spawning, worker_id),
    return: #(state, []),
  )
  State(..state, spawning: remove_id(state.spawning, worker_id), idle: [
    worker_id,
    ..state.idle
  ])
  |> pump(now_ms, [])
}

pub fn on_test_started(
  state: State,
  worker_id: Int,
  call_id: Int,
  now_ms: Int,
) -> State {
  case current_call(state, worker_id, call_id) {
    Ok(entry) ->
      State(
        ..state,
        busy: dict.insert(
          state.busy,
          worker_id,
          BusyEntry(..entry, start_ms: now_ms),
        ),
      )
    Error(Nil) -> state
  }
}

pub fn on_test_finished(
  state: State,
  worker_id worker_id: Int,
  call_id call_id: Int,
  outcome test_outcome: Outcome,
  completed_at_ms completed_at_ms: Int,
  now_ms now_ms: Int,
) -> #(State, List(Action)) {
  case current_call(state, worker_id, call_id) {
    Ok(entry) -> {
      let #(state1, test_result) =
        complete_busy(state, worker_id, entry, test_outcome, completed_at_ms)
      State(..state1, idle: [worker_id, ..state1.idle])
      |> pump(now_ms, [EmitResult(test_result)])
    }
    Error(Nil) -> #(state, [])
  }
}

pub fn on_worker_timed_out(
  state: State,
  worker_id: Int,
  call_id: Int,
  now_ms: Int,
) -> #(State, List(Action)) {
  case state.timeout, current_call(state, worker_id, call_id) {
    Timeout(timeout_ms), Ok(entry) -> {
      let #(state1, actions_rev) =
        time_out_busy(state, worker_id, entry, timeout_ms, now_ms, [])
      pump(state1, now_ms, actions_rev)
    }
    _, _ -> #(state, [])
  }
}

pub fn on_timeout_tick(state: State, now_ms: Int) -> #(State, List(Action)) {
  use <- bool.guard(when: state.finished, return: #(state, []))
  case state.timeout {
    Infinity -> #(state, [])
    Timeout(timeout_ms) -> {
      let #(state1, actions_rev) =
        dict.fold(state.busy, #(state, []), fn(acc, worker_id, entry) {
          let #(cur, acts) = acc
          case now_ms - entry.start_ms >= timeout_ms {
            False -> acc
            True ->
              time_out_busy(cur, worker_id, entry, timeout_ms, now_ms, acts)
          }
        })
      pump(state1, now_ms, actions_rev)
    }
  }
}

pub fn on_worker_exited(
  state: State,
  worker_id: Int,
  reason: String,
  stack: List(test_failure.StackFrame),
  now_ms: Int,
) -> #(State, List(Action)) {
  use <- bool.guard(when: state.finished, return: #(state, []))
  case dict.get(state.busy, worker_id) {
    Ok(entry) -> {
      let #(state1, test_result) =
        complete_busy(
          state,
          worker_id,
          entry,
          outcome.crashed(reason, stack),
          now_ms,
        )
      pump(state1, now_ms, [EmitResult(test_result)])
    }
    Error(Nil) -> handle_idle_or_spawning_exit(state, worker_id, reason, now_ms)
  }
}

pub fn next_timeout_ms(state: State, now_ms: Int) -> Result(Int, Nil) {
  case state.timeout {
    Infinity -> Error(Nil)
    Timeout(timeout_ms) ->
      state.busy
      |> dict.values
      |> list.map(fn(entry) { entry.start_ms })
      |> list.reduce(int.min)
      |> result.map(fn(start) { int.max(0, start + timeout_ms - now_ms) })
  }
}

fn current_call(
  state: State,
  worker_id: Int,
  call_id: Int,
) -> Result(BusyEntry, Nil) {
  case state.finished, dict.get(state.busy, worker_id) {
    False, Ok(entry) if entry.call_id == call_id -> Ok(entry)
    _, _ -> Error(Nil)
  }
}

fn time_out_busy(
  state: State,
  worker_id: Int,
  entry: BusyEntry,
  timeout_ms: Int,
  now_ms: Int,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let #(state1, test_result) =
    complete_busy(state, worker_id, entry, outcome.timeout(timeout_ms), now_ms)
  #(state1, [EmitResult(test_result), KillWorker(worker_id), ..actions_rev])
}

fn complete_busy(
  state: State,
  worker_id: Int,
  entry: BusyEntry,
  test_outcome: Outcome,
  now_ms: Int,
) -> #(State, outcome.TestResult) {
  let test_result =
    outcome.TestResult(
      item: entry.item,
      outcome: test_outcome,
      duration: duration.milliseconds(int.max(0, now_ms - entry.start_ms)),
    )
  let next =
    State(..state, busy: dict.delete(state.busy, worker_id), results_rev: [
      test_result,
      ..state.results_rev
    ])
  #(next, test_result)
}

fn handle_idle_or_spawning_exit(
  state: State,
  worker_id: Int,
  reason: String,
  now_ms: Int,
) -> #(State, List(Action)) {
  let known =
    list.contains(state.spawning, worker_id)
    || list.contains(state.idle, worker_id)
  use <- bool.guard(when: !known, return: #(state, []))

  let state1 =
    State(
      ..state,
      spawning: remove_id(state.spawning, worker_id),
      idle: remove_id(state.idle, worker_id),
      worker_failures: state.worker_failures + 1,
    )

  case state1.worker_failures >= max_worker_failures {
    False -> pump(state1, now_ms, [])
    True -> {
      let #(drained, actions_rev) =
        drain_remaining(
          state1,
          "Worker pool could not continue: " <> reason,
          [],
        )
      pump(drained, now_ms, actions_rev)
    }
  }
}

fn remove_id(ids: List(Int), target: Int) -> List(Int) {
  list.filter(ids, fn(id) { id != target })
}

fn drain_remaining(
  state: State,
  error_message: String,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let drained = State(..state, queue: [], remaining_runnable: 0)
  list.fold(state.queue, #(drained, actions_rev), fn(acc, job) {
    let #(cur, acts) = acc
    let test_result = case job {
      Skip(test_) -> skipped_result(test_)
      Run(test_) ->
        outcome.TestResult(
          item: test_,
          outcome: outcome.generic_failure(error_message),
          duration: duration.milliseconds(0),
        )
    }
    #(State(..cur, results_rev: [test_result, ..cur.results_rev]), [
      EmitResult(test_result),
      ..acts
    ])
  })
}

fn skipped_result(test_: discovery.Test) -> outcome.TestResult {
  outcome.TestResult(
    item: test_,
    outcome: outcome.Skipped,
    duration: duration.milliseconds(0),
  )
}

fn pump(
  state: State,
  now_ms: Int,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let #(state1, actions_rev1) = dispatch_loop(state, now_ms, actions_rev)
  let #(state2, actions_rev2) = spawn_loop(state1, actions_rev1)
  case state2.queue, dict.is_empty(state2.busy) {
    [], True -> finish_pool(state2, now_ms, actions_rev2)
    _, _ -> #(state2, list.reverse(actions_rev2))
  }
}

fn dispatch_loop(
  state: State,
  now_ms: Int,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let active = dict.size(state.busy) + list.length(state.spawning)
  case active < state.limit, state.queue {
    True, [Skip(test_), ..rest] -> {
      let test_result = skipped_result(test_)
      let next =
        State(..state, queue: rest, results_rev: [
          test_result,
          ..state.results_rev
        ])
      dispatch_loop(next, now_ms, [EmitResult(test_result), ..actions_rev])
    }
    True, [Run(test_), ..rest] ->
      case state.idle {
        [] -> #(state, actions_rev)
        [worker_id, ..rest_idle] -> {
          let call_id = state.next_call_id
          let entry = BusyEntry(call_id:, item: test_, start_ms: now_ms)
          let action =
            RunTest(
              worker_id:,
              call_id:,
              module: test_.module,
              name: test_.name,
              check_results: state.check_results,
              timeout: state.timeout,
            )
          let next =
            State(
              ..state,
              queue: rest,
              remaining_runnable: state.remaining_runnable - 1,
              idle: rest_idle,
              busy: dict.insert(state.busy, worker_id, entry),
              next_call_id: call_id + 1,
            )
          dispatch_loop(next, now_ms, [action, ..actions_rev])
        }
      }
    _, _ -> #(state, actions_rev)
  }
}

fn spawn_loop(
  state: State,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let idle_count = list.length(state.idle)
  let spawning_count = list.length(state.spawning)
  let total_workers = dict.size(state.busy) + spawning_count + idle_count
  let should_spawn =
    state.worker_failures < max_worker_failures
    && total_workers < state.limit
    && idle_count + spawning_count < state.remaining_runnable

  use <- bool.guard(when: !should_spawn, return: #(state, actions_rev))
  let worker_id = state.next_worker_id
  let next =
    State(
      ..state,
      spawning: [worker_id, ..state.spawning],
      next_worker_id: worker_id + 1,
    )
  spawn_loop(next, [SpawnWorker(worker_id), ..actions_rev])
}

fn finish_pool(
  state: State,
  now_ms: Int,
  actions_rev: List(Action),
) -> #(State, List(Action)) {
  let actions_rev =
    list.fold(list.append(state.idle, state.spawning), actions_rev, fn(acc, id) {
      [KillWorker(id), ..acc]
    })
  let finished_state = State(..state, idle: [], spawning: [], finished: True)
  let runtime =
    int.max(0, now_ms - state.start_ms)
    |> duration.milliseconds
  let final_action = Finish(results: list.reverse(state.results_rev), runtime:)
  #(finished_state, list.reverse([final_action, ..actions_rev]))
}
