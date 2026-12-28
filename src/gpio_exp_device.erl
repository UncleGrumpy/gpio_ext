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

-module(gpio_exp_device).

-moduledoc """
The device state machine: one `gen_statem` per expander, which tracks its pins.

Every expander of the configuration is one of these, registered under the plain name the
configuration gives it and supervised as a permanent child of the tree, so a device that
crashes is restarted with everything else of the tree staying up. The state machine owns
the driver of its IC and the question the driver cannot answer about itself: whether the
driven levels of the IC are known. They are `tracked` once the registers of an IC that
holds its own output state have been read, and for an IC that cannot be read back -
write-only latches, lost shadows - they are `unknown` until the first drive of this run
has succeeded; after a restart they are `unknown` again, and while the driver of an absent
device cannot start, they retry it every `retry_ms`.

While the state is `unknown`, reading and driving still work: the driver answers what it
can, and a level it cannot know is `unknown` per pin. A device whose driver never starts
answers `{error, {unavailable, Why}}` instead.

The device answers its expander's pin functions beside its pin count, from the
configuration, in either state.

This module is not intended for standalone use: it is started by `m:gpio_exp`, and
callers talk to it through that module only.
""".
-behaviour(gen_statem).

-include("gpio_exp.hrl").

%% Functions called from external modules
-export([start/1, start_link/1, stop/1]).
%% internal gen_statem functions
-export([callback_mode/0, init/1, terminate/3]).
%% internal state functions
-export([tracked/3, unknown/3]).

%% The state of one device: its record of the configuration, the driver module, and the
%% driver's own state, or the reason a driver that could not start failed with.
-record(device, {
    expander :: #expander{},
    driver :: module(),
    driver_state :: {ok, term()} | {error, term()}
}).

-doc """
Starts the device state machine of one expander, linked to its caller, registered under
its name.
""".
-spec start_link(Expander :: #expander{}) -> {ok, pid()} | {error, term()}.
start_link(#expander{name = Name} = Expander) ->
    gen_statem:start_link({local, Name}, ?MODULE, Expander, []).

-doc """
As `start_link/1`, but the state machine is not linked to its caller.

It is what `gpio_exp:start/1` starts: unlinked and unsupervised, registered under
the name of the expander, stopped with `stop/1`.
""".
-spec start(Expander :: #expander{}) -> {ok, pid()} | {error, term()}.
start(#expander{name = Name} = Expander) ->
    gen_statem:start({local, Name}, ?MODULE, Expander, []).

-doc """
Stops a device state machine by pid.

A device that runs under a tree is restarted by the supervisor as soon as it is gone;
`stop/1` is for the unlinked tree of `gpio_exp:start/1`. Stopping a device that is
already gone answers `ok`.
""".
-spec stop(Pid :: pid()) -> ok | {error, term()}.
stop(Pid) when is_pid(Pid) ->
    try gen_statem:stop(Pid, normal, ?STOP_TIMEOUT_MS) of
        ok -> ok
    catch
        exit:noproc -> ok;
        exit:{noproc, _} -> ok;
        exit:Reason -> {error, Reason}
    end;
stop(_Ref) ->
    {error, badarg}.

-doc """
The state functions of this module: every state has its function.
""".
-spec callback_mode() -> state_functions.
callback_mode() ->
    state_functions.

-doc """
Starts the driver and picks the first state.

The driver of an IC that holds its output state is read on start, so the device is
`tracked` at once. The driver of an IC that cannot be read back leaves the device
`unknown` until the first drive. A driver that does not start leaves the device `unknown`
too, retrying every `retry_ms`. A driver module that lacks a callback of the behaviour is
refused the same way, with `{bad_driver, Module, Missing}` as the reason. The device traps
exits here, so that a supervisor's shutdown runs `terminate/3`.
""".
-spec init(Expander :: #expander{}) ->
    {ok, tracked | unknown, #device{}}
    | {ok, unknown, #device{}, [{state_timeout, pos_integer(), init_retry}]}.
init(Expander) ->
    process_flag(trap_exit, true),
    Driver = Expander#expander.driver,
    Env = env(Expander),
    case driver_start(Driver, Env) of
        {ok, DriverState} ->
            case Driver:reads_back() of
                true -> {ok, tracked, new(Expander, Driver, {ok, DriverState})};
                false -> {ok, unknown, new(Expander, Driver, {ok, DriverState})}
            end;
        {error, Why} ->
            Data = new(Expander, Driver, {error, Why}),
            {ok, unknown, Data, [{state_timeout, Expander#expander.retry_ms, init_retry}]}
    end.

-doc """
Logs the reason a device ends.

The device holds nothing that needs releasing: the bus belongs to the bus owner, and the
driver has nothing to let go of.
""".
-spec terminate(Reason :: term(), State :: atom(), Data :: #device{}) -> ok.
terminate(Reason, _State, _Data) ->
    logger:notice(?MODULE_STRING ++ " terminating with reason: ~p", [Reason]),
    ok.

%%%=============================================================================
%%% The tracked state: the driven levels of the IC are known
%%%=============================================================================

-doc """
The tracked state: every call goes to the driver, and a drive keeps the state.
""".
-spec tracked({call, term()}, term(), #device{}) ->
    {next_state, tracked | unknown, #device{}, [{reply, term(), term()}]}
    | {next_state, tracked | unknown, #device{}}
    | {stop, term(), #device{}}.
tracked({call, From}, pin_count, Data) ->
    {next_state, tracked, Data, [
        {reply, From, {ok, (Data#device.expander)#expander.pins}}
    ]};
tracked({call, From}, pin_functions, Data) ->
    {next_state, tracked, Data, [
        {reply, From, {ok, (Data#device.expander)#expander.functions}}
    ]};
tracked({call, From}, Request, Data) ->
    handle(Request, From, Data, tracked);
tracked(info, {'EXIT', Parent, Reason}, Data) ->
    exit_of(Parent, Reason, Data);
tracked(info, _Msg, Data) ->
    {next_state, tracked, Data}.

%%%=============================================================================
%%% The unknown state: no driven level of this run is known yet, or the driver is down
%%%=============================================================================

-doc """
The unknown state: a call goes to the driver, and the first successful drive moves the
device to `tracked`; a failed driver retries here on its state timeout.
""".
-spec unknown({call, term()} | state_timeout, term(), #device{}) ->
    {next_state, tracked | unknown, #device{}, Actions :: list()}
    | {next_state, unknown, #device{}}
    | {stop, term(), #device{}}.
unknown({call, From}, pin_count, Data) ->
    {next_state, unknown, Data, [
        {reply, From, {ok, (Data#device.expander)#expander.pins}}
    ]};
unknown({call, From}, pin_functions, Data) ->
    {next_state, unknown, Data, [
        {reply, From, {ok, (Data#device.expander)#expander.functions}}
    ]};
unknown({call, From}, Request, Data) ->
    handle(Request, From, Data, unknown);
unknown(state_timeout, init_retry, Data = #device{driver_state = {error, _}}) ->
    retry_init(Data);
unknown(state_timeout, _Other, Data) ->
    {next_state, unknown, Data};
unknown(info, {'EXIT', Parent, Reason}, Data) ->
    exit_of(Parent, Reason, Data);
unknown(info, _Msg, Data) ->
    {next_state, unknown, Data}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% Starts the driver. A module that lacks a callback of the behaviour is refused
%% before anything of it is called.
-spec driver_start(module(), gpio_exp_driver:env()) -> {ok, term()} | {error, term()}.
driver_start(Driver, Env) ->
    case gpio_exp_driver:check(Driver) of
        ok -> Driver:init(Env);
        {error, _} = Error -> Error
    end.

%% Every pin of a list is a pin of the IC. The API checks before it calls; this is
%% the same check again, so a device called directly refuses one too, before the
%% driver sees it.
-spec pins_ok([term()], #device{}) -> ok | {error, {invalid_value, pin, term()}}.
pins_ok(Pins, #device{expander = #expander{pins = Count}}) ->
    pin_range_ok(Pins, Count).

-spec pin_range_ok([term()], pos_integer()) -> ok | {error, {invalid_value, pin, term()}}.
pin_range_ok([], _Count) ->
    ok;
pin_range_ok([Pin | Rest], Count) when is_integer(Pin), Pin >= 0, Pin < Count ->
    pin_range_ok(Rest, Count);
pin_range_ok([Pin | _], _Count) ->
    {error, {invalid_value, pin, Pin}}.

%% The answer to every call, and the transition a successful drive makes.
-spec handle(term(), {pid(), term()}, #device{}, tracked | unknown) ->
    {next_state, tracked | unknown, #device{}, [{reply, term(), term()}]}.
handle(_Request, From, Data = #device{driver_state = {error, Why}}, _State) ->
    %% A driver that never started: nothing can be read or driven.
    {next_state, unknown, Data, [{reply, From, {error, {unavailable, Why}}}]};
handle(Request, From, Data, State) ->
    case request(Request, Data) of
        {ok, Reply, unchanged, _Driven} ->
            {next_state, State, Data, [{reply, From, Reply}]};
        {ok, Reply, NewDriverState, Driven} ->
            Next =
                case Driven andalso State =:= unknown of
                    %% The first successful drive is what makes the levels known.
                    true -> tracked;
                    false -> State
                end,
            {next_state, Next, Data#device{driver_state = {ok, NewDriverState}}, [
                {reply, From, Reply}
            ]};
        {error, Reason} ->
            {next_state, State, Data, [{reply, From, {error, Reason}}]}
    end.

%% Runs one request against the driver. The fourth element says whether the request was
%% a drive, whose success moves the unknown state to tracked.
-spec request(term(), #device{}) ->
    {ok, term(), term(), boolean()} | {error, term()}.
request(levels, #device{driver = Driver, driver_state = {ok, DS}}) ->
    keep(Driver:levels(DS));
request(driven, #device{driver = Driver, driver_state = {ok, DS}}) ->
    keep(Driver:driven(DS));
request(directions, #device{driver = Driver, driver_state = {ok, DS}}) ->
    keep(Driver:directions(DS));
request(pulls, #device{driver = Driver, driver_state = {ok, DS}}) ->
    keep(Driver:pulls(DS));
request(polarity, #device{driver = Driver, driver_state = {ok, DS}}) ->
    keep(Driver:polarity(DS));
request({drive, Pins, Level}, Data = #device{driver = Driver, driver_state = {ok, DS}}) ->
    case pins_ok(Pins, Data) of
        ok ->
            case Driver:drive(Pins, Level, DS) of
                {ok, NewDS} -> {ok, ok, NewDS, true};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end;
request(
    {set_directions, Pins, Direction}, Data = #device{driver = Driver, driver_state = {ok, DS}}
) ->
    case pins_ok(Pins, Data) of
        ok -> keep_state(Driver:set_directions(Pins, Direction, DS));
        {error, _} = Error -> Error
    end;
request({set_pulls, Pins, Pull}, Data = #device{driver = Driver, driver_state = {ok, DS}}) ->
    case pins_ok(Pins, Data) of
        ok -> keep_state(Driver:set_pulls(Pins, Pull, DS));
        {error, _} = Error -> Error
    end;
request({set_polarity, Pins, P}, Data = #device{driver = Driver, driver_state = {ok, DS}}) ->
    case pins_ok(Pins, Data) of
        ok -> keep_state(Driver:set_polarity(Pins, P, DS));
        {error, _} = Error -> Error
    end.

%% A read whose answer carries no new knowledge of the levels: the driver's answer
%% is what the caller gets, a drive alone moves the unknown state to tracked.
-spec keep({ok, term()} | {error, term()}) ->
    {ok, {ok, term()}, unchanged, boolean()} | {error, term()}.
keep({ok, Answer}) ->
    {ok, {ok, Answer}, unchanged, false};
keep({error, _} = Error) ->
    Error.

-spec keep_state({ok, term()} | {error, term()}) ->
    {ok, ok, term(), boolean()} | {error, term()}.
keep_state({ok, NewDriverState}) ->
    {ok, ok, NewDriverState, false};
keep_state({error, _} = Error) ->
    Error.

%% Tries the driver again, `retry_ms` after the last failure.
-spec retry_init(#device{}) ->
    {next_state, tracked | unknown, #device{}, Actions :: list()}
    | {next_state, unknown, #device{}, [{state_timeout, pos_integer(), init_retry}]}.
retry_init(Data = #device{expander = Expander, driver = Driver}) ->
    case Driver:init(env(Expander)) of
        {ok, DriverState} ->
            Next =
                case Driver:reads_back() of
                    true -> tracked;
                    false -> unknown
                end,
            {next_state, Next, Data#device{driver_state = {ok, DriverState}}, []};
        {error, Why} ->
            {next_state, unknown, Data#device{driver_state = {error, Why}}, [
                {state_timeout, Expander#expander.retry_ms, init_retry}
            ]}
    end.

%% The parent's exit stops the device with the same reason: a supervisor's shutdown and
%% a killed owner both end the device the way they ended the tree.
-spec exit_of(pid(), term(), #device{}) -> {stop, term(), #device{}}.
exit_of(_Parent, Reason, Data) ->
    {stop, Reason, Data}.

-spec new(#expander{}, module(), {ok, term()} | {error, term()}) -> #device{}.
new(Expander, Driver, DriverState) ->
    #device{expander = Expander, driver = Driver, driver_state = DriverState}.

-spec env(#expander{}) -> gpio_exp_driver:env().
env(#expander{
    bus = Bus,
    address = Address,
    lines = Lines,
    pins = Pins,
    initial = Initial,
    chips = Chips
}) ->
    Env = #{bus => Bus, pins => Pins, initial => Initial, chips => Chips},
    Env1 =
        case Address of
            undefined -> Env;
            _ -> Env#{address => Address}
        end,
    case Lines =:= #{} of
        true -> Env1;
        false -> Env1#{lines => Lines}
    end.
