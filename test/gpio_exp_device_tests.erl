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

-module(gpio_exp_device_tests).

-behaviour(supervisor).

-include_lib("eunit/include/eunit.hrl").
-include("gpio_exp.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

%% The registers the doubles use in the stand-in's register file.
-define(REG_LEVELS, 16#00).
-define(REG_LATCH, 16#01).

%% The supervisor callback the restart tests use through supervised/1.
-export([init/1]).

-spec tracked_test_() -> [tuple()].
tracked_test_() ->
    gpio_exp_test:with_doubles([
        {"a readable IC starts tracked and answers the levels", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<2#1010>>),
            {ok, Pid} = start(#{driver => tracked_driver, name => d1, bus => Bus}),
            tracked = state(Pid),
            {ok, [0, 1, 0, 1, 0, 0, 0, 0]} = call(Pid, levels),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"a drive on a readable IC is a read-modify-write of the latch", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LATCH, <<2#1100>>),
            {ok, Pid} = start(#{driver => tracked_driver, name => d2, bus => Bus}),
            ok = call(Pid, {drive, [0], 1}),
            {ok, [1, 0, 1, 1, 0, 0, 0, 0]} = call(Pid, driven),
            {ok, [output, input | _]} = call(Pid, directions),
            %% The read-modify-write's read is in read_bytes; the log of the
            %% writes is the one write of the changed latch.
            [[Bus, 16#20, ?REG_LATCH, <<2#1101>>]] = i2c:calls(write_bytes),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"unsupported callbacks pass through", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => tracked_driver, name => d3, bus => Bus}),
            {error, unsupported} = call(Pid, pulls),
            {error, unsupported} = call(Pid, polarity),
            {error, unsupported} = call(Pid, {set_pulls, [0], up}),
            {error, unsupported} = call(Pid, {set_polarity, [0], inverted}),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the device answers its pin count", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<16#00>>),
            {ok, Pid} = start(#{driver => tracked_driver, name => d3b, bus => Bus}),
            {ok, 8} = call(Pid, pin_count),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the device answers its IC in the tracked state", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<16#00>>),
            {ok, Pid} = start(#{driver => tracked_driver, name => d3d, bus => Bus}),
            {ok, test_ic} = call(Pid, ic),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"a pin beyond the IC's pins is refused before the driver sees it", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => tracked_driver, name => d3c, bus => Bus}),
            tracked = state(Pid),
            {error, {invalid_value, pin, 99}} = call(Pid, {drive, [99], 1}),
            {error, {invalid_value, pin, -1}} = call(Pid, {set_pulls, [-1], up}),
            [] = i2c:calls(write_bytes),
            tracked = state(Pid),
            ok = gpio_exp_device:stop(Pid)
        end}
    ]).

-spec unknown_test_() -> [tuple()].
unknown_test_() ->
    gpio_exp_test:with_doubles([
        {"a write-only IC starts unknown and answers unknown levels", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d4, bus => Bus}),
            unknown = state(Pid),
            {ok, Levels} = call(Pid, levels),
            [unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown] = Levels,
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the first successful drive moves unknown to tracked", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d5, bus => Bus}),
            ok = call(Pid, {drive, [2], 1}),
            tracked = state(Pid),
            {ok, [0, 0, 1, 0, 0, 0, 0, 0]} = call(Pid, driven),
            %% The direction register was written by init, the latch by the drive.
            [
                [Bus, 16#20, 16#02, <<16#FF>>],
                [Bus, 16#20, 16#03, <<16#04>>]
            ] = i2c:calls(write_bytes),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"a failed drive keeps the state unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d6, bus => Bus}),
            ok = i2c:set_error({Bus, 16#20, 16#03}, {error, nack}),
            {error, {i2c_error, nack}} = call(Pid, {drive, [2], 1}),
            unknown = state(Pid),
            {ok, [unknown | _]} = call(Pid, driven),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"a setting does not move the state", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d6b, bus => Bus}),
            ok = call(Pid, {set_directions, [0], input}),
            unknown = state(Pid),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the device answers its IC in the unknown state", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d6c, bus => Bus}),
            unknown = state(Pid),
            {ok, test_ic} = call(Pid, ic),
            ok = gpio_exp_device:stop(Pid)
        end}
    ]).

-spec restart_test_() -> [tuple()].
restart_test_() ->
    gpio_exp_test:with_doubles([
        {"a crashed write-only device comes back unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Sup} = supervised(#{driver => shadow_driver, name => d7, bus => Bus}),
            {ok, Pid} = wait_started(d7),
            ok = call(Pid, {drive, [0], 1}),
            tracked = state(Pid),
            %% A supervisor restart runs init/1 again: the shadow is lost.
            exit(Pid, kill),
            {ok, Pid2} = wait_restarted(d7, Pid, Sup),
            unknown = state(Pid2),
            {ok, [unknown | _]} = call(Pid2, driven),
            ok = stop_supervisor(Sup)
        end},
        {"a crashed readable device comes back tracked", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<16#FF>>),
            {ok, Sup} = supervised(#{driver => tracked_driver, name => d8, bus => Bus}),
            {ok, Pid} = wait_started(d8),
            tracked = state(Pid),
            exit(Pid, kill),
            {ok, Pid2} = wait_restarted(d8, Pid, Sup),
            tracked = state(Pid2),
            ok = stop_supervisor(Sup)
        end}
    ]).

-spec init_retry_test_() -> [tuple()].
init_retry_test_() ->
    gpio_exp_test:with_doubles([
        {"a driver that cannot start answers unavailable and retries", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            %% The device is absent: the init read of the tracked double fails.
            ok = i2c:set_error({Bus, 16#20}, {error, nack}),
            {ok, Pid} =
                start(#{driver => tracked_driver, name => d9, bus => Bus, retry_ms => 50}),
            unknown = state(Pid),
            {error, {unavailable, {i2c_error, nack}}} = call(Pid, levels),
            {error, {unavailable, {i2c_error, nack}}} = call(Pid, {drive, [0], 1}),
            %% The pin count is the record's, answered while the driver is down too.
            {ok, 8} = call(Pid, pin_count),
            %% The device appears: the next retry succeeds.
            ok = i2c:clear_errors(),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<0>>),
            {ok, [0, 0, 0, 0, 0, 0, 0, 0]} = wait_levels(Pid),
            tracked = state(Pid),
            ok = gpio_exp_device:stop(Pid)
        end}
    ]).

-spec functions_test_() -> [tuple()].
functions_test_() ->
    gpio_exp_test:with_doubles([
        {"a GPIO-driven expander hands its driver its lines, pins, initial and chips", fun() ->
            {ok, Pid} = start(#{
                driver => functions_driver,
                name => f1,
                bus => undefined,
                address => undefined,
                lines => #{ser => 13, srclk => 12, rclk => 14},
                pins => 16,
                initial => 0,
                chips => 2
            }),
            {ok, #{env := Env}} = call(Pid, levels),
            ?assertEqual(
                #{
                    bus => undefined,
                    lines => #{ser => 13, srclk => 12, rclk => 14},
                    pins => 16,
                    initial => 0,
                    chips => 2
                },
                Env
            ),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"an I2C expander still gets its address and no lines", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{
                driver => functions_driver,
                name => f2,
                bus => Bus,
                address => 16#20,
                pins => 8,
                initial => 0,
                chips => 1
            }),
            {ok, #{env := Env}} = call(Pid, levels),
            ?assertEqual(
                #{bus => Bus, address => 16#20, pins => 8, initial => 0, chips => 1},
                Env
            ),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the device answers its pin functions in the tracked state", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, ?REG_LEVELS, <<16#00>>),
            {ok, Pid} = start(#{
                driver => tracked_driver,
                name => f3,
                bus => Bus,
                functions => #{0 => led, 1 => button}
            }),
            tracked = state(Pid),
            Expected = #{0 => led, 1 => button},
            {ok, Expected} = call(Pid, pin_functions),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"the device answers its pin functions while its driver never started", fun() ->
            {ok, Pid} = start(#{
                driver => functions_driver,
                name => f4,
                bus => unavailable,
                address => undefined,
                lines => #{ser => 13, srclk => 12, rclk => 14},
                pins => 16,
                functions => #{4 => amp_enable}
            }),
            unknown = state(Pid),
            Expected = #{4 => amp_enable},
            {ok, Expected} = call(Pid, pin_functions),
            {ok, 16} = call(Pid, pin_count),
            {error, {unavailable, unavailable}} = call(Pid, levels),
            {error, {unavailable, unavailable}} = call(Pid, driven),
            {error, {unavailable, unavailable}} = call(Pid, directions),
            {error, {unavailable, unavailable}} = call(Pid, {drive, [0], 1}),
            unknown = state(Pid),
            ok = gpio_exp_device:stop(Pid)
        end},
        {"a sparse pin function map is answered as it is", fun() ->
            {ok, Pid} = start(#{
                driver => functions_driver,
                name => f5,
                bus => undefined,
                address => undefined,
                lines => #{data => 5, clk => 6},
                pins => 8,
                functions => #{4 => amp_enable}
            }),
            Expected = #{4 => amp_enable},
            {ok, Expected} = call(Pid, pin_functions),
            ok = gpio_exp_device:stop(Pid)
        end}
    ]).

-spec exit_test_() -> [tuple()].
exit_test_() ->
    gpio_exp_test:with_doubles([
        {"the parent's exit stops the device", fun({_Variant, Params}) ->
            process_flag(trap_exit, true),
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => shadow_driver, name => d10, bus => Bus}),
            Pid ! {'EXIT', self(), shutdown},
            receive
                {'EXIT', Pid, shutdown} -> ok
            after 5000 ->
                erlang:error(stop_timeout)
            end,
            process_flag(trap_exit, false),
            flush()
        end}
    ]).

-spec driver_check_test_() -> [tuple()].
driver_check_test_() ->
    gpio_exp_test:with_doubles([
        {"a driver that lacks a callback is refused at start", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Pid} = start(#{driver => lame_driver, name => d11, bus => Bus}),
            unknown = state(Pid),
            {error, {unavailable, {bad_driver, lame_driver, [{set_polarity, 3}]}}} =
                call(Pid, pulls),
            ok = gpio_exp_device:stop(Pid)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

-spec init(Args :: [#expander{}]) -> {ok, {map(), [map()]}}.
init([Expander]) ->
    {ok, {#{strategy => one_for_one, intensity => 3, period => 5}, [child(Expander)]}}.

%% @private
%% Starts the device under a supervisor of this test module, so a killed device is
%% restarted: the restart tests need the real path. The supervisor is linked to the
%% test process and goes when the test ends.
-spec supervised(map()) -> {ok, pid()} | {error, term()}.
supervised(Spec) ->
    supervisor:start_link(?MODULE, [expander_of(Spec)]).

%% @private
-spec expander_of(map()) -> #expander{}.
expander_of(#{driver := Driver, name := Name, bus := Bus} = Spec) ->
    #expander{
        name = Name,
        ic = test_ic,
        driver = Driver,
        address = maps:get(address, Spec, 16#20),
        lines = maps:get(lines, Spec, #{}),
        chips = maps:get(chips, Spec, 1),
        functions = maps:get(functions, Spec, #{}),
        pins = maps:get(pins, Spec, 8),
        initial = maps:get(initial, Spec, 16#00),
        retry_ms = maps:get(retry_ms, Spec, 5000),
        bus = Bus
    }.

%% @private
-spec child(#expander{}) -> map().
child(Expander) ->
    #{
        id => Expander#expander.name,
        start => {gpio_exp_device, start_link, [Expander]},
        restart => permanent,
        shutdown => 5000,
        type => worker,
        modules => [gpio_exp_device]
    }.

%% @private
%% Starts a device of the double's expander record, registered under its name.
-spec start(map()) -> {ok, pid()} | {error, term()}.
start(Spec) ->
    gpio_exp_device:start_link(expander_of(Spec)).

%% @private
%% The device process of a name once a (re)start has registered it, at most five
%% seconds.
-spec wait_started(atom()) -> {ok, pid()}.
wait_started(Name) ->
    wait_started(Name, 50).

%% @private
-spec wait_started(atom(), pos_integer()) -> {ok, pid()}.
wait_started(_Name, Tries) when Tries =< 0 ->
    erlang:error(start_timeout);
wait_started(Name, Tries) ->
    case whereis(Name) of
        undefined ->
            timer:sleep(100),
            wait_started(Name, Tries - 1);
        Pid ->
            {ok, Pid}
    end.

%% @private
%% The pid a restart registered under `Name`: the old device's 'DOWN' proves the kill
%% reached the supervisor, and a call to the supervisor queues behind the exit signal
%% that starts the new device, so `whereis/1` is the new process once the call answers.
-spec wait_restarted(atom(), pid(), pid()) -> {ok, pid()}.
wait_restarted(Name, OldPid, Supervisor) ->
    Ref = erlang:monitor(process, OldPid),
    receive
        {'DOWN', Ref, process, OldPid, _Reason} -> ok
    after 5000 ->
        erlang:error(start_timeout)
    end,
    _ = supervisor:which_children(Supervisor),
    New = whereis(Name),
    true = is_pid(New) andalso New =/= OldPid,
    {ok, New}.

%% @private
%% Waits for a fresh levels answer, for the retry test: the first answers can be
%% unavailable while the retry timer has not fired yet.
-spec wait_levels(pid()) -> {ok, [term()]}.
wait_levels(Pid) ->
    wait_levels(Pid, 50).

%% @private
-spec wait_levels(pid(), pos_integer()) -> {ok, [term()]}.
wait_levels(_Pid, Tries) when Tries =< 0 ->
    erlang:error(retry_timeout);
wait_levels(Pid, Tries) ->
    case call(Pid, levels) of
        {ok, _} = Ok ->
            Ok;
        {error, _} ->
            timer:sleep(100),
            wait_levels(Pid, Tries - 1)
    end.

%% @private
%% Stops the test's supervisor and waits until it is gone; the device goes with it.
-spec stop_supervisor(pid()) -> ok.
stop_supervisor(Sup) ->
    Ref = erlang:monitor(process, Sup),
    exit(Sup, normal),
    receive
        {'DOWN', Ref, process, Sup, _} -> ok
    after 5000 ->
        erlang:error(stop_timeout)
    end.

%% @private
%% The gen_statem state name, the way the house reads it.
-spec state(pid()) -> atom().
state(Pid) ->
    element(1, sys:get_state(Pid)).

%% @private
%% A call to the device; the reply action reaches the caller as the answer.
-spec call(pid(), term()) -> term().
call(Pid, Request) ->
    gen_statem:call(Pid, Request, 5000).

%% @private
%% Drains the mailbox, for the exit test.
-spec flush() -> ok.
flush() ->
    receive
        _ -> flush()
    after 0 ->
        ok
    end.
