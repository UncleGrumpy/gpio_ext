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

-module(gpio_exp_pcf857x_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#20).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the port and writes nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, #{}} = gpio_exp_pcf857x:init(env(Bus, 8, 16#FF)),
            [[Bus, ?ADDRESS, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"a silent device answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_pcf857x:init(env(Bus, 8, 16#FF))
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"a bare read answers the actual levels", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 0, <<2#10000001>>),
            {ok, [1, 0, 0, 0, 0, 0, 0, 1]} =
                gpio_exp_pcf857x:levels(state(Bus, 8, 16#FF)),
            %% init's read, then the levels read.
            [[Bus, ?ADDRESS, 1], [Bus, ?ADDRESS, 1]] = i2c:calls(read_bytes)
        end},
        {"the PCF8575 is read as two bytes, port 0 first", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 0, <<2#00000001, 2#00010000>>),
            {ok, Levels} = gpio_exp_pcf857x:levels(state(Bus, 16, 16#FFFF)),
            [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0] = Levels,
            [[Bus, ?ADDRESS, 2], [Bus, ?ADDRESS, 2]] = i2c:calls(read_bytes)
        end}
    ]).

-spec driven_test_() -> [tuple()].
driven_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels answer unknown before the first drive", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus, 8, 16#FF),
            {ok, [unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown]} =
                gpio_exp_pcf857x:driven(State),
            {ok, [unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown]} =
                gpio_exp_pcf857x:directions(State)
        end},
        {"the first drive writes initial with the driven bit cleared", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_pcf857x:drive([3], 0, state(Bus, 8, 16#FF)),
            [[Bus, ?ADDRESS, <<2#11110111>>]] = i2c:calls(write_bytes),
            {ok, [1, 1, 1, 0, 1, 1, 1, 1]} = gpio_exp_pcf857x:driven(State1),
            {ok, [input, input, input, output, input, input, input, input]} =
                gpio_exp_pcf857x:directions(State1)
        end},
        {"a later drive changes only the given pins of the shadow", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_pcf857x:drive([3], 0, state(Bus, 8, 16#FF)),
            {ok, State2} = gpio_exp_pcf857x:drive([3], 1, State1),
            [[_, _, <<2#11110111>>], [_, _, <<2#11111111>>]] = i2c:calls(write_bytes),
            {ok, [1, 1, 1, 1, 1, 1, 1, 1]} = gpio_exp_pcf857x:driven(State2)
        end},
        {"the PCF8575 is written as two bytes, port 0 first", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, _State} = gpio_exp_pcf857x:drive([8], 0, state(Bus, 16, 16#FFFF)),
            [[Bus, ?ADDRESS, <<16#FF, 16#FE>>]] = i2c:calls(write_bytes)
        end},
        {"a failing write answers the error and keeps the shadow", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_pcf857x:drive([3], 0, state(Bus, 8, 16#FF)),
            ok = i2c:set_error({Bus, ?ADDRESS}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_pcf857x:drive([4], 0, State1),
            {ok, [1, 1, 1, 0, 1, 1, 1, 1]} = gpio_exp_pcf857x:driven(State1),
            ok = i2c:clear_errors()
        end}
    ]).

-spec set_directions_test_() -> [tuple()].
set_directions_test_() ->
    gpio_exp_test:with_doubles([
        {"making a pin an input latches it high, an output low", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, _S1} = gpio_exp_pcf857x:set_directions([3], input, state(Bus, 8, 16#F7)),
            [[Bus, ?ADDRESS, <<2#11111111>>]] = i2c:calls(write_bytes),
            {ok, State1} = gpio_exp_pcf857x:set_directions(
                [3], output, state(Bus, 8, 16#F7)
            ),
            [[Bus, ?ADDRESS, <<2#11111111>>], [Bus, ?ADDRESS, <<2#11110111>>]] =
                i2c:calls(write_bytes),
            {ok, [input, input, input, output, input, input, input, input]} =
                gpio_exp_pcf857x:directions(State1)
        end},
        {"on the PCF8575 the whole port is written, port 0 first", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, _S1} = gpio_exp_pcf857x:set_directions(
                [9], input, state(Bus, 16, 16#FDFF)
            ),
            [[Bus, ?ADDRESS, <<16#FF, 16#FF>>]] = i2c:calls(write_bytes),
            {ok, State1} = gpio_exp_pcf857x:set_directions(
                [9], output, state(Bus, 16, 16#FDFF)
            ),
            [[Bus, ?ADDRESS, <<16#FF, 16#FF>>], [Bus, ?ADDRESS, <<16#FF, 16#FD>>]] =
                i2c:calls(write_bytes),
            {ok, Directions} = gpio_exp_pcf857x:directions(State1),
            [
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                output,
                input,
                input,
                input,
                input,
                input,
                input
            ] =
                Directions
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"no pulls and no polarity", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus, 8, 16#FF),
            {error, unsupported} = gpio_exp_pcf857x:pulls(State),
            {error, unsupported} = gpio_exp_pcf857x:polarity(State),
            {error, unsupported} = gpio_exp_pcf857x:set_pulls([0], up, State),
            {error, unsupported} = gpio_exp_pcf857x:set_polarity([0], inverted, State)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The env a driver is started with, against the bus the test opened, the pin count
%% and the `initial` bitmap of the configuration.
-spec env(term(), pos_integer(), non_neg_integer()) -> gpio_exp_driver:env().
env(Bus, Pins, Initial) ->
    #{bus => Bus, address => ?ADDRESS, pins => Pins, initial => Initial}.

%% @private
%% The driver state init/1 returns.
-spec state(term(), pos_integer(), non_neg_integer()) -> map().
state(Bus, Pins, Initial) ->
    {ok, State} = gpio_exp_pcf857x:init(env(Bus, Pins, Initial)),
    State.
