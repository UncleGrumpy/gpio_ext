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

-module(gpio_exp_bus).

-moduledoc """
The owner of the one I2C bus of a tree.

On the ESP32 port driver the bus is a port, and an AtomVM port is not linked to the
process that opened it: it lives until something closes it. This process owns the bus
handle, is linked to the supervisor that started it, watches that supervisor, and closes
the bus it opened when the owner goes `'DOWN'` or when it is stopped - so the bus of a
tree is closed whatever way the tree ends. A handle the caller handed over is served but
never closed. The transfers of the devices run in the devices themselves; this process
only opens, holds and closes.
""".
-behaviour(gen_server).

-include("gpio_exp.hrl").

-export([handle/1, start/1, start_link/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_continue/2, handle_info/2, terminate/2]).

%% The state of the owner: the bus handle it serves, whether it opened the bus itself
%% and so closes it when it stops, and its owner, watched by a monitor.
-record(bus, {
    handle :: term(),
    opened = false :: boolean(),
    owner :: {pid(), reference()}
}).

-doc """
Starts the bus owner, linked to its caller.

`Arg` is `{open, Params, Owner}`, with the parameters of the bus the library opens, and the
`pid()` of the owner, which is the supervisor that starts this process and names itself. A bus
that cannot be opened is retried `?BUS_OPEN_TRIES` times, `?BUS_OPEN_RETRY_MS` apart, while
the previous owner of the same peripheral may still be closing it; the start answers
`{error, Reason}` when it still cannot.
""".
-spec start_link(Arg :: {open, map(), pid()}) ->
    {ok, pid()} | {error, term()}.
start_link(Arg) ->
    gen_server:start_link(?MODULE, [Arg], []).

-doc """
As `start_link/1`, but the owner is not linked to its caller.

It is what `gpio_exp:start/1` starts: unlinked, watching the owner it was given,
which is the process that called it.
""".
-spec start(Arg :: {open, map(), pid()}) ->
    {ok, pid()} | {error, term()}.
start(Arg) ->
    gen_server:start(?MODULE, [Arg], []).

-doc """
Stops a bus owner, which closes the bus it opened and never one it was given.

Stopping an owner that is already gone answers `ok`.
""".
-spec stop(Pid :: pid()) -> ok | {error, term()}.
stop(Pid) when is_pid(Pid) ->
    try gen_server:stop(Pid, normal, ?STOP_TIMEOUT_MS) of
        ok -> ok
    catch
        exit:noproc -> ok;
        exit:{noproc, _} -> ok;
        exit:Reason -> {error, Reason}
    end;
stop(_Ref) ->
    {error, badarg}.

-doc """
The bus handle an owner serves.
""".
-spec handle(Pid :: pid()) -> {ok, term()} | {error, term()}.
handle(Pid) when is_pid(Pid) ->
    try gen_server:call(Pid, handle, ?CALL_TIMEOUT_MS) of
        Reply -> Reply
    catch
        exit:noproc -> {error, not_started};
        exit:{noproc, _} -> {error, not_started};
        exit:{timeout, _} -> {error, timeout};
        exit:timeout -> {error, timeout};
        exit:Reason -> {error, Reason}
    end;
handle(_Ref) ->
    {error, badarg}.

-doc """
Opens the bus, traps exits, and watches the owner.

An exit signal, a supervisor's shutdown among them, reaches `terminate/2` because of the
trap, and closes the bus the owner opened.
""".
-spec init(Args :: [{open, map(), pid()}]) ->
    {ok, #bus{}} | {stop, Reason :: term()}.
init([{open, Params, Owner}]) ->
    process_flag(trap_exit, true),
    case open_bus(Params, ?BUS_OPEN_TRIES, ?BUS_OPEN_RETRY_MS) of
        {ok, Handle} ->
            {ok, #bus{handle = Handle, opened = true, owner = watch(Owner)}};
        {error, Reason} ->
            {stop, Reason}
    end.

-doc """
Answers `handle/1`, and everything else with `{error, bad_request}`.
""".
-spec handle_call(Request :: term(), From :: {pid(), term()}, State :: #bus{}) ->
    {reply, term(), #bus{}}.
handle_call(handle, _From, State) ->
    {reply, {ok, State#bus.handle}, State};
handle_call(_Request, _From, State) ->
    {reply, {error, bad_request}, State}.

-doc """
Ignores every cast.
""".
-spec handle_cast(Request :: term(), State :: #bus{}) -> {noreply, #bus{}}.
handle_cast(_Request, State) ->
    {noreply, State}.

-doc """
Ignores every continue.
""".
-spec handle_continue(Continue :: term(), State :: #bus{}) -> {noreply, #bus{}}.
handle_continue(_Continue, State) ->
    {noreply, State}.

-doc """
Stops with `normal` when the owner goes `'DOWN'` or its exit arrives, which closes the bus
it opened in `terminate/2`; ignores everything else.
""".
-spec handle_info(Info :: term(), State :: #bus{}) ->
    {noreply, #bus{}} | {stop, normal, #bus{}}.
handle_info({'DOWN', Ref, process, Pid, _Reason}, State = #bus{owner = {Pid, Ref}}) ->
    {stop, normal, State};
handle_info({'EXIT', Pid, _Reason}, State = #bus{owner = {Pid, _Ref}}) ->
    {stop, normal, State};
handle_info(_Info, State) ->
    {noreply, State}.

-doc """
Closes the bus when the owner opened it, and never one it was given.
""".
-spec terminate(Reason :: term(), State :: #bus{}) -> ok.
terminate(_Reason, #bus{opened = true, handle = Handle}) ->
    _ = gpio_exp_i2c:close(Handle),
    ok;
terminate(_Reason, _State) ->
    ok.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% Watches the owner, so that its death closes the bus even when the owner was killed
%% without the trap being able to run `terminate/2`.
-spec watch(pid()) -> {pid(), reference()}.
watch(Owner) ->
    {Owner, erlang:monitor(process, Owner)}.

%% Opens a bus the library owns, `Tries` times `RetryMs` apart: the previous owner of
%% the same peripheral may still be closing it.
-spec open_bus(map(), pos_integer(), non_neg_integer()) -> {ok, term()} | {error, term()}.
open_bus(Params, Tries, RetryMs) ->
    case gpio_exp_i2c:open(Params) of
        {ok, Handle} ->
            {ok, Handle};
        {error, _} = Error when Tries =< 1 ->
            Error;
        {error, _} ->
            timer:sleep(RetryMs),
            open_bus(Params, Tries - 1, RetryMs)
    end.
