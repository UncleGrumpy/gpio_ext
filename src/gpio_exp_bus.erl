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
The owner of the transports of a tree: the I2C bus and the gpio port.

On the ESP32 port driver an I2C bus is a port, and a gpio port is a port or a pid of the
`gpio` driver on AtomVM, and an AtomVM port is not linked to the process that opened it: it
lives until something closes it. This process owns the handle of each transport the tree
has, is linked to the supervisor that started it, watches that supervisor, and closes the
handles it opened when the owner goes `'DOWN'` or when it is stopped - so the transports of
a tree are closed whatever way the tree ends.

An I2C bus handle the caller handed over is served but never closed. There is no hand-over
for the gpio port: the port is global and no per-pin ownership exists, so the caller has
nothing to hand over; the library opens gpio and configures the lines its expanders name.
The transfers of the devices run in the devices themselves; this process only opens, holds
and closes.
""".
-behaviour(gen_server).

-include("gpio_exp.hrl").

-export([handle/1, start/1, start_link/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_continue/2, handle_info/2, terminate/2]).

%% The state of the owner: for each transport either false when the tree has none, or
%% the handle the owner serves and whether it opened the handle itself and so closes it
%% when it stops; and its owner, watched by a monitor.
-record(bus, {
    i2c = false :: false | {term(), boolean()},
    gpio = false :: false | {term(), boolean()},
    owner :: {pid(), reference()}
}).

-doc """
Starts the transport owner, linked to its caller.

`Arg` is `{open, Config, Owner}`, with the parsed configuration whose `i2c` parameters
and `gpio` parameters the library opens when they are there, and the `pid()` of the owner,
which is the supervisor that starts this process and names itself. Each transport present
is opened with its layer's `open/1`, the I2C bus before the gpio port; a transport that
cannot be opened is retried `?BUS_OPEN_TRIES` times, `?BUS_OPEN_RETRY_MS` apart, while
the previous owner of the same peripheral may still be closing it; the start answers
`{error, Reason}` when it still cannot, and whatever was opened before is closed again.
""".
-spec start_link(Arg :: {open, #config{}, pid()}) ->
    {ok, pid()} | {error, term()}.
start_link(Arg) ->
    gen_server:start_link(?MODULE, [Arg], []).

-doc """
As `start_link/1`, but the owner is not linked to its caller.

It is what `gpio_exp:start/1` starts: unlinked, watching the owner it was given,
which is the process that called it.
""".
-spec start(Arg :: {open, #config{}, pid()}) ->
    {ok, pid()} | {error, term()}.
start(Arg) ->
    gen_server:start(?MODULE, [Arg], []).

-doc """
Stops a transport owner, which closes each transport it opened and never an I2C bus it
was given.

There is no hand-over for the gpio port: one the owner opened is closed here. Stopping an
owner that is already gone answers `ok`.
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
The handles an owner serves, by transport.

`Handles` is a map holding the `i2c` handle and/or the `gpio` handle the owner serves -
exactly the transports the tree has.
""".
-spec handle(Pid :: pid()) -> {ok, #{i2c => term(), gpio => term()}} | {error, term()}.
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
Opens the transports, traps exits, and watches the owner.

The I2C bus is opened before the gpio port. An exit signal, a supervisor's shutdown
among them, reaches `terminate/2` because of the trap, and closes the transports the owner
opened. A transport that cannot be opened closes what was opened before it and stops the
start with its reason.
""".
-spec init(Args :: [{open, #config{}, pid()}]) ->
    {ok, #bus{}} | {stop, Reason :: term()}.
init([{open, Config, Owner}]) ->
    process_flag(trap_exit, true),
    case open_transports(Config, Owner) of
        {ok, State} ->
            {ok, State};
        {error, Reason} ->
            {stop, Reason}
    end.

-doc """
Answers `handle/1`, and everything else with `{error, bad_request}`.
""".
-spec handle_call(Request :: term(), From :: {pid(), term()}, State :: #bus{}) ->
    {reply, term(), #bus{}}.
handle_call(handle, _From, State) ->
    {reply, {ok, handles(State)}, State};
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
Stops with `normal` when the owner goes `'DOWN'` or its exit arrives, which closes the
transports it opened in `terminate/2`; ignores everything else.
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
Closes each transport the owner opened, and never an I2C bus it was given.
""".
-spec terminate(Reason :: term(), State :: #bus{}) -> ok.
terminate(_Reason, #bus{i2c = I2c, gpio = Gpio}) ->
    close_transport(i2c, I2c),
    close_transport(gpio, Gpio),
    ok.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% Watches the owner, so that its death closes the transports even when the owner was
%% killed without the trap being able to run `terminate/2`.
-spec watch(pid()) -> {pid(), reference()}.
watch(Owner) ->
    {Owner, erlang:monitor(process, Owner)}.

%% The transports the owner serves, keyed by transport.
-spec handles(#bus{}) -> #{i2c => term(), gpio => term()}.
handles(#bus{i2c = I2c, gpio = Gpio}) ->
    case {I2c, Gpio} of
        {false, false} ->
            #{};
        {{I2cHandle, _}, false} ->
            #{i2c => I2cHandle};
        {false, {GpioHandle, _}} ->
            #{gpio => GpioHandle};
        {{I2cHandle, _}, {GpioHandle, _}} ->
            #{i2c => I2cHandle, gpio => GpioHandle}
    end.

%% Opens the transports the configuration names, the I2C bus before the gpio port, and
%% watches the owner. A transport that fails closes the one opened before it.
-spec open_transports(#config{}, pid()) -> {ok, #bus{}} | {error, term()}.
open_transports(#config{i2c = I2c, gpio = Gpio}, Owner) ->
    case open_i2c(I2c) of
        {ok, I2cState} ->
            case open_gpio(Gpio) of
                {ok, GpioState} ->
                    {ok, #bus{i2c = I2cState, gpio = GpioState, owner = watch(Owner)}};
                {error, Reason} ->
                    close_transport(i2c, I2cState),
                    {error, Reason}
            end;
        {error, Reason} ->
            {error, Reason}
    end.

-spec open_i2c(undefined | map()) -> {ok, false | {term(), boolean()}} | {error, term()}.
open_i2c(undefined) ->
    {ok, false};
open_i2c(Params) ->
    case open_transport(i2c, Params, ?BUS_OPEN_TRIES, ?BUS_OPEN_RETRY_MS) of
        {ok, Handle} -> {ok, {Handle, true}};
        {error, _} = Error -> Error
    end.

-spec open_gpio(undefined | map()) -> {ok, false | {term(), boolean()}} | {error, term()}.
open_gpio(undefined) ->
    {ok, false};
open_gpio(Params) ->
    case open_transport(gpio, Params, ?BUS_OPEN_TRIES, ?BUS_OPEN_RETRY_MS) of
        {ok, Handle} -> {ok, {Handle, true}};
        {error, _} = Error -> Error
    end.

-spec open_transport(i2c | gpio, map(), pos_integer(), non_neg_integer()) ->
    {ok, term()} | {error, term()}.
open_transport(i2c, Params, Tries, RetryMs) ->
    open_retry(fun() -> gpio_exp_i2c:open(Params) end, Tries, RetryMs);
open_transport(gpio, Params, Tries, RetryMs) ->
    open_retry(fun() -> gpio_exp_gpio:open(Params) end, Tries, RetryMs).

%% Opens a transport the library owns, `Tries` times `RetryMs` apart: the previous owner
%% of the same peripheral may still be closing it.
-spec open_retry(fun(() -> {ok, term()} | {error, term()}), pos_integer(), non_neg_integer()) ->
    {ok, term()} | {error, term()}.
open_retry(Open, Tries, RetryMs) ->
    case Open() of
        {ok, Handle} ->
            {ok, Handle};
        {error, _} = Error when Tries =< 1 ->
            Error;
        {error, _} ->
            timer:sleep(RetryMs),
            open_retry(Open, Tries - 1, RetryMs)
    end.

%% Closes a transport the owner opened, and never a handle it was given.
-spec close_transport(i2c | gpio, false | {term(), boolean()}) -> ok.
close_transport(_Transport, false) ->
    ok;
close_transport(_Transport, {_Handle, false}) ->
    ok;
close_transport(i2c, {Handle, true}) ->
    _ = gpio_exp_i2c:close(Handle),
    ok;
close_transport(gpio, {Handle, true}) ->
    _ = gpio_exp_gpio:close(Handle),
    ok.
