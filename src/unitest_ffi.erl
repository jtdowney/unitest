-module(unitest_ffi).

-export([
    default_workers/0,
    execute_pool/6,
    skip/0
]).

default_workers() ->
    erlang:system_info(schedulers_online).

skip() ->
    throw({gleam_unitest, skip}).

now_ms() ->
    erlang:monotonic_time(millisecond).

execute_pool(Jobs, Workers, CheckResults, Timeout, OnResult, OnDone) ->
    {State, Actions} = unitest@internal@pool:init(Jobs, Workers, CheckResults, Timeout, now_ms()),
    Driver = #{
        by_id => #{},
        by_pid => #{},
        on_result => OnResult,
        on_done => OnDone
    },
    run_driver(State, Actions, Driver),
    nil.

run_driver(State, [], #{by_id := ById, by_pid := ByPid} = Driver) ->
    RecvTimeout =
        case unitest@internal@pool:next_timeout_ms(State, now_ms()) of
            {error, nil} -> infinity;
            {ok, Ms} -> Ms
        end,
    receive
        {test_outcome, Pid, CallId, Outcome, CompletedAt} ->
            case maps:find(Pid, ByPid) of
                {ok, WorkerId} ->
                    #{WorkerId := {Pid, MonRef, Deadline}} = ById,
                    demonitor(MonRef, [flush]),
                    Driver1 = remove_worker(WorkerId, Pid, Driver),
                    Now = now_ms(),
                    {State1, Actions} =
                        case Deadline =/= infinity andalso CompletedAt >= Deadline of
                            true ->
                                unitest@internal@pool:on_worker_timed_out(
                                    State, WorkerId, CallId, Now
                                );
                            false ->
                                unitest@internal@pool:on_test_finished(
                                    State, WorkerId, CallId, Outcome, CompletedAt, Now
                                )
                        end,
                    run_driver(State1, Actions, Driver1);
                error ->
                    run_driver(State, [], Driver)
            end;
        {'DOWN', _MonRef, process, Pid, Reason} when is_map_key(Pid, ByPid) ->
            flush_test_outcome(Pid),
            #{Pid := WorkerId} = ByPid,
            Driver1 = remove_worker(WorkerId, Pid, Driver),
            {State1, Actions} =
                unitest@internal@pool:on_worker_exited(
                    State, WorkerId, inspect_term(Reason), [], now_ms()
                ),
            run_driver(State1, Actions, Driver1)
    after RecvTimeout ->
        {State1, Actions} = unitest@internal@pool:on_timeout_tick(State, now_ms()),
        run_driver(State1, Actions, Driver)
    end;
run_driver(State, [{emit_result, TR} | Rest], #{on_result := OnResult} = Driver) ->
    OnResult(TR),
    run_driver(State, Rest, Driver);
run_driver(State, [{spawn_worker, WorkerId} | Rest], Driver) ->
    {State1, More} = unitest@internal@pool:on_worker_ready(State, WorkerId, now_ms()),
    run_driver(State1, More ++ Rest, Driver);
run_driver(
    State,
    [{run_test, WorkerId, CallId, ModuleBin, NameBin, CheckResults, Timeout} | Rest],
    Driver
) ->
    Parent = self(),
    Start = now_ms(),
    Deadline =
        case Timeout of
            infinity -> infinity;
            {timeout, TimeoutMs} -> Start + TimeoutMs
        end,
    State1 = unitest@internal@pool:on_test_started(State, WorkerId, CallId, Start),
    {Pid, MonRef} = spawn_monitor(fun() ->
        Outcome = run_test(ModuleBin, NameBin, CheckResults),
        Parent ! {test_outcome, self(), CallId, Outcome, now_ms()}
    end),
    Driver1 = add_worker(WorkerId, Pid, MonRef, Deadline, Driver),
    run_driver(State1, Rest, Driver1);
run_driver(State, [{kill_worker, WorkerId} | Rest], #{by_id := ById} = Driver) ->
    case maps:find(WorkerId, ById) of
        {ok, {Pid, MonRef, _Deadline}} ->
            kill_and_flush(Pid, MonRef),
            run_driver(State, Rest, remove_worker(WorkerId, Pid, Driver));
        error ->
            run_driver(State, Rest, Driver)
    end;
run_driver(_State, [{finish, Results, RuntimeMs} | _Rest], #{on_done := OnDone}) ->
    OnDone(Results, RuntimeMs),
    ok.

add_worker(WorkerId, Pid, MonRef, Deadline, #{by_id := ById, by_pid := ByPid} = Driver) ->
    Driver#{
        by_id := maps:put(WorkerId, {Pid, MonRef, Deadline}, ById),
        by_pid := maps:put(Pid, WorkerId, ByPid)
    }.

remove_worker(WorkerId, Pid, #{by_id := ById, by_pid := ByPid} = Driver) ->
    Driver#{
        by_id := maps:remove(WorkerId, ById),
        by_pid := maps:remove(Pid, ByPid)
    }.

kill_and_flush(Pid, MonRef) ->
    exit(Pid, kill),
    receive
        {'DOWN', MonRef, process, Pid, _} -> ok
    end,
    flush_test_outcome(Pid).

flush_test_outcome(Pid) ->
    receive
        {test_outcome, Pid, _, _, _} -> flush_test_outcome(Pid)
    after 0 -> ok
    end.

run_test(ModuleBin, NameBin, CheckResults) ->
    ModuleConverted = binary:replace(ModuleBin, <<"/">>, <<"@">>, [global]),
    Module = erlang:binary_to_atom(ModuleConverted, utf8),
    Name = erlang:binary_to_atom(NameBin, utf8),
    try Module:Name() of
        {error, Reason} when CheckResults =:= true ->
            unitest@internal@outcome:error_return(gleam@string:inspect(Reason));
        _ ->
            passed
    catch
        {gleam_unitest, skip} ->
            skipped;
        _Class:Reason:Stack ->
            parse_error(Reason, Stack)
    end.

parse_error(Reason, Stack) when is_map(Reason) ->
    case maps:get(gleam_error, Reason, undefined) of
        Tag when Tag =:= assert; Tag =:= panic; Tag =:= todo; Tag =:= let_assert ->
            unitest@internal@outcome:from_gleam_error(normalize_gleam_error(Reason));
        _ ->
            unitest@internal@outcome:crashed(inspect_term(Reason), build_stack(Stack))
    end;
parse_error(undef, [{M, F, A, _} | _]) ->
    unitest@internal@outcome:undef(
        atom_to_binary(M, utf8), atom_to_binary(F, utf8), frame_arity(A)
    );
parse_error(undef, _) ->
    unitest@internal@outcome:generic_failure(<<"Undefined function">>);
parse_error(Reason, Stack) ->
    unitest@internal@outcome:crashed(inspect_term(Reason), build_stack(Stack)).

normalize_gleam_error(Map) ->
    maps:fold(
        fun(K, V, Acc) ->
            maps:put(atom_to_binary(K, utf8), normalize_gleam_field(K, V), Acc)
        end,
        #{},
        Map
    ).

normalize_gleam_field(value, V) ->
    gleam@string:inspect(V);
normalize_gleam_field(K, V) when (K =:= left orelse K =:= right) andalso is_map(V) ->
    normalize_gleam_error(V);
normalize_gleam_field(arguments, V) when is_list(V) ->
    [normalize_expr(E) || E <- V];
normalize_gleam_field(_K, V) when is_atom(V) ->
    atom_to_binary(V, utf8);
normalize_gleam_field(_K, V) ->
    V.

normalize_expr(Expr) when is_map(Expr) ->
    normalize_gleam_error(Expr);
normalize_expr(_Expr) ->
    #{<<"kind">> => <<"unevaluated">>}.

inspect_term(Term) ->
    unicode:characters_to_binary(io_lib:format("~tp", [Term])).

build_stack(Stack) when is_list(Stack) ->
    [build_frame(Entry) || Entry <- Stack];
build_stack(_) ->
    [].

build_frame({M, F, A, Info}) ->
    unitest@internal@outcome:stack_frame(
        atom_to_binary(M, utf8),
        atom_to_binary(F, utf8),
        frame_arity(A),
        frame_file(proplists:get_value(file, Info)),
        proplists:get_value(line, Info, 0)
    ).

frame_file(undefined) ->
    <<>>;
frame_file(RawFile) ->
    case unicode:characters_to_binary(RawFile) of
        Bin when is_binary(Bin) -> Bin;
        _ -> <<>>
    end.

frame_arity(Args) when is_list(Args) ->
    length(Args);
frame_arity(N) when is_integer(N) ->
    N.
