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

-module(gpio_exp_pi4io_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

%% The registers of the IC, one byte each.
-define(REG_DIR, 16#03).
-define(REG_LATCH, 16#05).
-define(REG_HIZ, 16#07).
-define(REG_PULL_EN, 16#0B).
-define(REG_PULL_SEL, 16#0D).
-define(REG_INPUT, 16#0F).
-define(ADDRESS, 16#44).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the direction register and writes nothing", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<16#00>>),
            {ok, #{}} = gpio_exp_pi4io:init(env(Bus)),
            [[Bus, ?ADDRESS, ?REG_DIR, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"init answers the error of a silent device", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, ?REG_DIR}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_pi4io:init(env(Bus))
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"a drive is three read-modify-writes in the glitch-free order", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_LATCH, <<2#00010000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#11111111>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00000000>>),
            {ok, #{}} = gpio_exp_pi4io:drive([5], 1, state(Bus)),
            %% The latch bit first, then the high-impedance bit off, then the
            %% direction bit; every register read before it is written, and only
            %% pin 5's bits change.
            %% The call log starts with the open of the bus, the direction read
            %% of init/1, then the three read-modify-writes, latch first.
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, ?REG_DIR, 1]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_LATCH, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_LATCH, <<2#00110000>>]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_HIZ, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_HIZ, <<2#11011111>>]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_DIR, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_DIR, <<2#00100000>>]}
            ] = i2c:calls(),
            {ok, 2#00110000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_LATCH)
        end},
        {"a drive to low clears the latch bit and still makes the pin an output", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_LATCH, <<2#00100000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#00100000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00000000>>),
            {ok, #{}} = gpio_exp_pi4io:drive([5], 0, state(Bus)),
            {ok, 2#00000000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_LATCH),
            {ok, 2#00000000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_HIZ),
            {ok, 2#00100000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_DIR)
        end},
        {"a failing latch read answers the error and touches nothing", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, ?REG_LATCH}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_pi4io:drive([5], 1, state(Bus)),
            [] = i2c:calls(write_bytes)
        end},
        {"a failing high-impedance read stops before the direction register", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_LATCH, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<16#FF>>),
            ok = i2c:set_error({Bus, ?ADDRESS, ?REG_HIZ}, {error, bus_error}),
            {error, {i2c_error, bus_error}} = gpio_exp_pi4io:drive([5], 1, state(Bus)),
            %% The latch was written, the high-impedance read failed, and the
            %% direction register was never touched.
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, ?REG_DIR, 1]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_LATCH, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_LATCH, <<2#00100000>>]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_HIZ, 1]}
            ] = i2c:calls(),
            ok = i2c:clear_errors()
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels come from the input status and the driven latch", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            %% Pin 0 and pin 1 are driven outputs high, pin 2 a driven output
            %% left high-impedance, pins 3 and 4 inputs reading high, pins 5 to 7
            %% inputs reading low.
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_INPUT, <<2#00011010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00000111>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_LATCH, <<2#00000011>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#00000100>>),
            {ok, Levels} = levels(Bus),
            [1, 1, unknown, 1, 1, 0, 0, 0] = Levels
        end},
        {"a register that cannot be read fails the whole reading", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, ?REG_HIZ}, {error, nack}),
            {error, {i2c_error, nack}} = levels(Bus),
            ok = i2c:clear_errors()
        end}
    ]).

-spec driven_test_() -> [tuple()].
driven_test_() ->
    gpio_exp_test:with_doubles([
        {"driven answers the latch of driven pins, unknown for the rest", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00001100>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_LATCH, <<2#00001000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#00000100>>),
            {ok, [unknown, unknown, unknown, 1, unknown, unknown, unknown, unknown]} =
                driven(Bus)
        end}
    ]).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    gpio_exp_test:with_doubles([
        {"the directions come from the direction register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#10000001>>),
            {ok, [output, input, input, input, input, input, input, output]} = directions(Bus)
        end},
        {"a pin made an input has its direction bit cleared and its driver held off", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00100000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#00000000>>),
            {ok, #{}} = gpio_exp_pi4io:set_directions([5], input, state(Bus)),
            {ok, 2#00000000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_DIR),
            {ok, 2#00100000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_HIZ)
        end},
        {"a pin made an output has its direction bit set", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR, <<2#00000000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_HIZ, <<2#00100000>>),
            {ok, #{}} = gpio_exp_pi4io:set_directions([5], output, state(Bus)),
            {ok, 2#00100000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_DIR),
            %% The high-impedance register is left as it is: the level is unknown
            %% until the pin is driven.
            {ok, 2#00100000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_HIZ),
            {ok, [_, _, _, _, _, unknown, _, _]} = driven(Bus)
        end}
    ]).

-spec pulls_test_() -> [tuple()].
pulls_test_() ->
    gpio_exp_test:with_doubles([
        {"the pulls come from the two pull registers", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_EN, <<2#00000110>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_SEL, <<2#00000010>>),
            {ok, [none, up, down, none, none, none, none, none]} = pulls(Bus)
        end},
        {"a pull-up is selected before it is enabled", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_EN, <<2#00000000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_SEL, <<2#00000000>>),
            {ok, #{}} = gpio_exp_pi4io:set_pulls([3], up, state(Bus)),
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, ?REG_DIR, 1]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_PULL_SEL, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_PULL_SEL, <<2#00001000>>]},
                {read_bytes, [Bus, ?ADDRESS, ?REG_PULL_EN, 1]},
                {write_bytes, [Bus, ?ADDRESS, ?REG_PULL_EN, <<2#00001000>>]}
            ] = i2c:calls()
        end},
        {"no pull disables the enable bit", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_EN, <<2#11111111>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_SEL, <<2#00001000>>),
            {ok, #{}} = gpio_exp_pi4io:set_pulls([3], none, state(Bus)),
            {ok, 2#11110111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_PULL_EN)
        end},
        {"a pull-down clears the select bit and enables", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_EN, <<2#00000000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_PULL_SEL, <<2#00001000>>),
            {ok, #{}} = gpio_exp_pi4io:set_pulls([3], down, state(Bus)),
            {ok, 2#00000000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_PULL_SEL),
            {ok, 2#00001000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_PULL_EN)
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"the IC has no polarity register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, unsupported} = gpio_exp_pi4io:polarity(state(Bus)),
            {error, unsupported} =
                gpio_exp_pi4io:set_polarity([0], inverted, state(Bus)),
            [] = i2c:calls(write_bytes)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The env a driver is started with, against the bus the test opened.
-spec env(term()) -> gpio_exp_driver:env().
env(Bus) ->
    #{bus => Bus, address => ?ADDRESS, pins => 8, initial => 16#00}.

%% @private
%% The driver state init/1 returns.
-spec state(term()) -> map().
state(Bus) ->
    {ok, State} = gpio_exp_pi4io:init(env(Bus)),
    State.

%% @private
%% A levels reading through a fresh state.
-spec levels(term()) -> {ok, [term()]} | {error, term()}.
levels(Bus) ->
    gpio_exp_pi4io:levels(state(Bus)).

%% @private
%% A driven reading through a fresh state.
-spec driven(term()) -> {ok, [term()]} | {error, term()}.
driven(Bus) ->
    gpio_exp_pi4io:driven(state(Bus)).

%% @private
%% A directions reading through a fresh state.
-spec directions(term()) -> {ok, [term()]} | {error, term()}.
directions(Bus) ->
    gpio_exp_pi4io:directions(state(Bus)).

%% @private
%% A pulls reading through a fresh state.
-spec pulls(term()) -> {ok, [term()]} | {error, term()}.
pulls(Bus) ->
    gpio_exp_pi4io:pulls(state(Bus)).
