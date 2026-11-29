-module(demo_ffi).

-export([crash/0]).

crash() ->
    erlang:error(simulated_crash).
