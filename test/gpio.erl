%%
%% Copyright (c) 2026 <winford@object.stream>
%% All rights reserved.
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%     http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.
%%
%%
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
%%

%% Stand-in for the AtomVM built-in `gpio` module, with the same exports.
%%
%% It models GPIO lines as a level and a direction per `{Handle, Line}`. `open/0`
%% answers a fresh handle, a tuple holding a unique reference, unless
%% `set_open_result/1` decided otherwise. `close/1` closes a handle, and every call on
%% a closed handle answers `{error, noproc}`, as the ESP32 port driver does on a port
%% that is gone. `read/2` answers the stored level of a line, `high` or `low`, default `low`:
%% an unconfigured pin reads low on the ESP32. `set_level/3` accepts `low`, `high`, `0`
%% or `1` and stores the level, `set_direction/3` records a direction, and `stop/0`
%% closes every open handle. A test drives a line as the outside world would with
%% `put/3`, and `get/2` reads the stored level of a line.
%%
%% What the hardware does on its own is injected with `set_error/2`, per handle or per
%% `{Handle, Line}`: an error tuple, a bare `error`, or a raise. Every call is logged in
%% order; `calls/0` and `calls/1` return the log, with arguments as the caller gave them.
%%
%% Exclusivity is not modelled: the real ESP32 driver allows one open `gpio` driver at a
%% time, while the double lets any number of handles be open at once. No test starts two
%% `gpio` trees, so nothing depends on it.
%%
%% The table belongs to the process that called `reset/0`, so that process has to stay
%% alive for as long as the double is used.

-module(gpio).

-export([open/0, close/1, read/2, set_direction/3, set_level/3, stop/0]).
%% Controlling the double from a test.
-export([
    reset/0,
    opened/0,
    put/3,
    get/2,
    directions/0,
    set_error/2,
    set_open_result/1,
    on_close/1,
    calls/0,
    calls/1
]).

-define(TABLE, gpio_exp_gpio_double).

-type handle() :: term().
-type line() :: term().
-type level() :: high | low.
-type direction() :: input | output | output_od.

%%%=============================================================================
%%% The interface the library uses
%%%=============================================================================

-spec open() -> term().
open() ->
    log(open, []),
    case lookup(open_result) of
        undefined ->
            Handle = {'$gpio', make_ref()},
            true = ets:insert(?TABLE, {{open, Handle}, true}),
            Handle;
        Result ->
            raise(Result)
    end.

-spec close(handle()) -> ok | {error, term()}.
close(Handle) ->
    log(close, [Handle]),
    case inject(Handle, undefined) of
        {injected, Result} ->
            raise(Result);
        none ->
            true = ets:delete(?TABLE, {open, Handle}),
            notify_close(Handle),
            ok
    end.

-spec read(handle(), line()) -> level() | error | {error, term()}.
read(Handle, Line) ->
    log(read, [Handle, Line]),
    call(Handle, Line, fun() -> level_of(Handle, Line) end).

-spec set_direction(handle(), line(), direction()) -> ok | error | {error, term()}.
set_direction(Handle, Line, Direction) ->
    log(set_direction, [Handle, Line, Direction]),
    call(Handle, Line, fun() ->
        true = ets:insert(?TABLE, {{direction, Handle, Line}, Direction}),
        ok
    end).

-spec set_level(handle(), line(), level() | 0 | 1) -> ok | error | {error, term()}.
set_level(Handle, Line, Level) ->
    log(set_level, [Handle, Line, Level]),
    call(Handle, Line, fun() ->
        true = ets:insert(?TABLE, {{level, Handle, Line}, normalize(Level)}),
        ok
    end).

-spec stop() -> ok.
stop() ->
    log(stop, []),
    true = ets:match_delete(?TABLE, {{open, '_'}, '_'}),
    ok.

%%%=============================================================================
%%% Controlling the double
%%%=============================================================================

-spec reset() -> ok.
reset() ->
    case ets:info(?TABLE) of
        undefined -> ok;
        _ -> ets:delete(?TABLE)
    end,
    _ = ets:new(?TABLE, [named_table, public, ordered_set]),
    ok.

%% The handles that are open.
-spec opened() -> [handle()].
opened() ->
    [Handle || {{open, Handle}, _} <- ets:match_object(?TABLE, {{open, '_'}, '_'})].

%% Drives a line as the outside world would: stores its level.
-spec put(handle(), line(), level()) -> ok.
put(Handle, Line, Level) ->
    true = ets:insert(?TABLE, {{level, Handle, Line}, normalize(Level)}),
    ok.

%% The stored level of a line, `low` when no test has set one.
-spec get(handle(), line()) -> level().
get(Handle, Line) ->
    level_of(Handle, Line).

%% The directions configured on any handle, by line.
-spec directions() -> #{line() => direction()}.
directions() ->
    maps:from_list([
        {Line, Direction}
     || {{direction, _Handle, Line}, Direction} <-
            ets:match_object(?TABLE, {{direction, '_', '_'}, '_'})
    ]).

%% Makes every call on `Handle`, or on `{Handle, Line}`, answer `Result` instead of
%% doing its work, or raise when `Result` is `{raise, Class, Reason}`.
-spec set_error(handle() | {handle(), line()}, term()) -> ok.
set_error(Spec, Result) ->
    true = ets:insert(?TABLE, {{error, Spec}, Result}),
    ok.

%% What `open/0` answers instead of a handle; `undefined` restores the default.
-spec set_open_result(term()) -> ok.
set_open_result(undefined) ->
    true = ets:delete(?TABLE, open_result),
    ok;
set_open_result(Result) ->
    true = ets:insert(?TABLE, {open_result, Result}),
    ok.

%% Makes every close of a handle report `{gpio_closed, Handle}` to `Pid`, until the
%% table is reset.
-spec on_close(pid()) -> ok.
on_close(Pid) ->
    true = ets:insert(?TABLE, {close_listener, Pid}),
    ok.

%% Every call in order, as `{Function, Arguments}`.
-spec calls() -> [{atom(), [term()]}].
calls() ->
    [Entry || {{call, _}, Entry} <- ets:match_object(?TABLE, {{call, '_'}, '_'})].

%% The arguments of every call to one function, in order.
-spec calls(atom()) -> [[term()]].
calls(Function) ->
    [Args || {F, Args} <- calls(), F =:= Function].

%%%=============================================================================
%%% Internals
%%%=============================================================================

%% Runs an operation on an open handle: a closed handle answers `{error, noproc}`, an
%% injected result wins over the operation, and anything the operation raises is left
%% to propagate as the platform would.
-spec call(handle(), line(), fun(() -> term())) -> term().
call(Handle, Line, Fun) ->
    case is_open(Handle) of
        false ->
            {error, noproc};
        true ->
            case inject(Handle, Line) of
                {injected, Result} -> raise(Result);
                none -> Fun()
            end
    end.

-spec is_open(handle()) -> boolean().
is_open(Handle) ->
    lookup({open, Handle}) =/= undefined.

%% The result injected for a line or a handle, a line's winning over the handle's.
-spec inject(handle(), line() | undefined) -> {injected, term()} | none.
inject(Handle, Line) when Line =/= undefined ->
    case lookup({error, {Handle, Line}}) of
        undefined -> inject(Handle, undefined);
        Result -> {injected, Result}
    end;
inject(Handle, undefined) ->
    case lookup({error, Handle}) of
        undefined -> none;
        Result -> {injected, Result}
    end.

-spec level_of(handle(), line()) -> level().
level_of(Handle, Line) ->
    case lookup({level, Handle, Line}) of
        undefined -> low;
        Level -> Level
    end.

-spec normalize(term()) -> level().
normalize(high) -> high;
normalize(1) -> high;
normalize(low) -> low;
normalize(0) -> low.

%% Tells the listener of `on_close/1`, if there is one, that `Handle` is closed.
-spec notify_close(handle()) -> ok.
notify_close(Handle) ->
    case lookup(close_listener) of
        undefined ->
            ok;
        Pid ->
            Pid ! {gpio_closed, Handle},
            ok
    end.

-spec lookup(term()) -> term().
lookup(Key) ->
    case ets:lookup(?TABLE, Key) of
        [{_, Value}] -> Value;
        [] -> undefined
    end.

-spec log(atom(), [term()]) -> true.
log(Function, Args) ->
    Count = ets:update_counter(?TABLE, calls, {2, 1}, {calls, 0}),
    ets:insert(?TABLE, {{call, Count}, {Function, Args}}).

%% Returns an injected result, or raises when it says so.
-spec raise(term()) -> term().
raise({raise, error, Reason}) -> erlang:error(Reason);
raise({raise, exit, Reason}) -> erlang:exit(Reason);
raise({raise, throw, Reason}) -> throw(Reason);
raise(Result) -> Result.
