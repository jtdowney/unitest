-module(unitest_test_ffi).

-export([
    run_plan_sync/6,
    busy_spin/1,
    reset_concurrency_tracker/1,
    enter_concurrent_fixture/2,
    max_observed_concurrency/1,
    new_collector/0,
    record_item/2,
    collected_items/1,
    schedule_stale_messages/0,
    exit_worker/0,
    is_main_thread/0,
    remember_later/2,
    expect_clean_after/2,
    spawn_late_crash/1,
    blocking_sync_sleep/1
]).

run_plan_sync(Plan, Workers, CheckResults, TimeoutMs, OnResult, Callback) ->
    Self = self(),
    unitest:execute_plan(
        Plan,
        Workers,
        CheckResults,
        TimeoutMs,
        OnResult,
        fun(Results, RuntimeMs) -> Self ! {plan_done, Results, RuntimeMs} end
    ),
    receive
        {plan_done, Results, RuntimeMs} ->
            Callback(Results, RuntimeMs)
    end.

busy_spin(Ms) ->
    Deadline = erlang:monotonic_time(millisecond) + Ms,
    busy_spin_loop(Deadline).

busy_spin_loop(Deadline) ->
    case erlang:monotonic_time(millisecond) < Deadline of
        true -> busy_spin_loop(Deadline);
        false -> nil
    end.

tracker_table(Key) ->
    binary_to_atom(<<"unitest_concurrency_", Key/binary>>, utf8).

reset_concurrency_tracker(Key) ->
    Table = tracker_table(Key),
    try
        ets:delete(Table)
    catch
        _:_ -> ok
    end,
    ets:new(Table, [named_table, public, bag]),
    nil.

enter_concurrent_fixture(Key, SleepMs) ->
    Table = tracker_table(Key),
    Start = erlang:monotonic_time(nanosecond),
    timer:sleep(SleepMs),
    End = erlang:monotonic_time(nanosecond),
    ets:insert(Table, {Start, End}),
    nil.

max_observed_concurrency(Key) ->
    Table = tracker_table(Key),
    Intervals = ets:tab2list(Table),
    ets:delete(Table),
    Events = lists:flatmap(fun({Start, End}) -> [{Start, 1}, {End, -1}] end, Intervals),
    Sorted = lists:sort(Events),
    {_, Max} =
        lists:foldl(
            fun({_Ts, Delta}, {Cur, Best}) ->
                Next = Cur + Delta,
                {Next, max(Best, Next)}
            end,
            {0, 0},
            Sorted
        ),
    Max.

new_collector() ->
    ets:new(unitest_collector, [ordered_set, public]).

record_item(Collector, Item) ->
    ets:insert(Collector, {erlang:unique_integer([monotonic]), Item}),
    nil.

collected_items(Collector) ->
    Items = [Item || {_Key, Item} <- ets:tab2list(Collector)],
    ets:delete(Collector),
    Items.

schedule_stale_messages() ->
    FakePid = self(),
    FakeRef = make_ref(),
    erlang:send_after(10, self(), {test_outcome, FakePid, FakeRef, passed, 0}),
    nil.

exit_worker() ->
    erlang:exit(self(), kill).

is_main_thread() ->
    false.

remember_later(Key, Ms) ->
    timer:sleep(Ms),
    put(Key, true),
    nil.

expect_clean_after(Key, Ms) ->
    timer:sleep(Ms),
    case get(Key) of
        true -> error(state_leaked);
        _ -> nil
    end.

spawn_late_crash(Ms) ->
    spawn_link(fun() ->
        timer:sleep(Ms),
        exit(late_boom)
    end),
    nil.

blocking_sync_sleep(Ms) ->
    timer:sleep(Ms),
    nil.
