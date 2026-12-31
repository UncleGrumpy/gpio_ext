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

-module(gpio_exp_tca8418_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#34).

%% The first register of each bank: status 0x14..0x16, out 0x17..0x19,
%% direction 0x23..0x25 and pull-up disable 0x2C..0x2E.
-define(REG_STATUS1, 16#14).
-define(REG_OUT1, 16#17).
-define(REG_DIR1, 16#23).
-define(REG_PULL1, 16#2C).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the first direction register and writes nothing", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR1, <<16#00>>),
            {ok, #{}} = gpio_exp_tca8418:init(env(Bus)),
            [[Bus, ?ADDRESS, ?REG_DIR1, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"a silent device answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, ?REG_DIR1}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_tca8418:init(env(Bus))
        end},
        {"the IC reads its output latches back", fun() ->
            ?assert(gpio_exp_tca8418:reads_back())
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"a drive sets the latch bits first, then the direction bits, per bank", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#17, <<16#10>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#18, <<16#10>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#19, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#23, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#24, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#25, <<16#00>>),
            {ok, #{}} = gpio_exp_tca8418:drive([0, 9, 17], 1, state(Bus)),
            %% Every output latch is written before the first direction bit, and
            %% only the banks that hold a requested pin are touched.
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#23, 1]},
                {read_bytes, [Bus, ?ADDRESS, 16#17, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#17, <<16#11>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#18, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#18, <<16#12>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#19, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#19, <<16#02>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#23, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#23, <<16#01>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#24, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#24, <<16#02>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#25, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#25, <<16#02>>]}
            ] = i2c:calls()
        end},
        {"a drive to low clears the latch bit and still makes the pin an output", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_OUT1, <<2#00100000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, ?REG_DIR1, <<2#00000000>>),
            {ok, #{}} = gpio_exp_tca8418:drive([5], 0, state(Bus)),
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#23, 1]},
                {read_bytes, [Bus, ?ADDRESS, 16#17, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#17, <<0>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#23, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#23, <<2#00100000>>]}
            ] = i2c:calls(),
            {ok, 0} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_OUT1),
            {ok, 2#00100000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, ?REG_DIR1)
        end},
        {"other pins keep their latch bits", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#17, <<2#10101010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#18, <<2#10101010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#19, <<2#11111100>>),
            {ok, #{}} = gpio_exp_tca8418:drive([1, 15, 17], 1, state(Bus)),
            {ok, 2#10101010} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#17),
            {ok, 2#10101010} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#18),
            {ok, 2#11111110} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#19)
        end},
        {"a failing latch read stops before the direction reads", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#17, <<16#00>>),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#18}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_tca8418:drive([0, 9], 1, state(Bus)),
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#23, 1]},
                {read_bytes, [Bus, ?ADDRESS, 16#17, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#17, <<1>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#18, 1]}
            ] = i2c:calls(),
            ok = i2c:clear_errors()
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels come from the three data status registers, one read each", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#14, <<2#10000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#15, <<2#00000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#16, <<2#00000010>>),
            {ok, Levels} = gpio_exp_tca8418:levels(state(Bus)),
            [
                1,
                0,
                0,
                0,
                0,
                0,
                0,
                1,
                1,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                1
            ] = Levels,
            [
                [Bus, ?ADDRESS, 16#23, 1],
                [Bus, ?ADDRESS, 16#14, 1],
                [Bus, ?ADDRESS, 16#15, 1],
                [Bus, ?ADDRESS, 16#16, 1]
            ] = i2c:calls(read_bytes)
        end},
        {"a register that cannot be read fails the whole reading", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#15}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_tca8418:levels(state(Bus)),
            ok = i2c:clear_errors()
        end}
    ]).

-spec driven_test_() -> [tuple()].
driven_test_() ->
    gpio_exp_test:with_doubles([
        {"driven answers the latch of output pins, unknown for inputs", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#17, <<2#00000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#18, <<16#AA>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#19, <<2#00000010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#23, <<2#00000101>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#24, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#25, <<2#00000010>>),
            {ok, Driven} = gpio_exp_tca8418:driven(state(Bus)),
            [
                1,
                unknown,
                0,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                1
            ] = Driven,
            [
                [Bus, ?ADDRESS, 16#23, 1],
                [Bus, ?ADDRESS, 16#17, 1],
                [Bus, ?ADDRESS, 16#18, 1],
                [Bus, ?ADDRESS, 16#19, 1],
                [Bus, ?ADDRESS, 16#23, 1],
                [Bus, ?ADDRESS, 16#24, 1],
                [Bus, ?ADDRESS, 16#25, 1]
            ] = i2c:calls(read_bytes)
        end}
    ]).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    gpio_exp_test:with_doubles([
        {"the directions come from the direction registers", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#23, <<2#10000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#24, <<2#00000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#25, <<2#00000001>>),
            {ok, Directions} = gpio_exp_tca8418:directions(state(Bus)),
            [
                output,
                input,
                input,
                input,
                input,
                input,
                input,
                output,
                output,
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                output,
                input
            ] = Directions
        end},
        {"a pin made an input clears its direction bit, an output sets it", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#23, <<2#00001000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#24, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#25, <<16#00>>),
            {ok, S1} = gpio_exp_tca8418:set_directions([3], input, state(Bus)),
            {ok, 16#00} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#23),
            {ok, S2} = gpio_exp_tca8418:set_directions([9, 17], output, S1),
            {ok, 2#00000010} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#24),
            {ok, 2#00000010} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#25),
            {ok, Directions} = gpio_exp_tca8418:directions(S2),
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
                input,
                input,
                output
            ] = Directions
        end}
    ]).

-spec pulls_test_() -> [tuple()].
pulls_test_() ->
    gpio_exp_test:with_doubles([
        {"the pulls come from the pull-up disable registers", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2C, <<2#00000101>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2D, <<2#00000010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2E, <<2#00000010>>),
            {ok, Pulls} = gpio_exp_tca8418:pulls(state(Bus)),
            [
                none,
                up,
                none,
                up,
                up,
                up,
                up,
                up,
                up,
                none,
                up,
                up,
                up,
                up,
                up,
                up,
                up,
                none
            ] = Pulls
        end},
        {"a pull-up clears the disable bit and no pull sets it", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2C, <<16#FF>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2D, <<16#FF>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#2E, <<2#11111100>>),
            {ok, S1} = gpio_exp_tca8418:set_pulls([0, 9], up, state(Bus)),
            {ok, 2#11111110} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#2C),
            {ok, 2#11111101} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#2D),
            {ok, 2#11111100} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#2E),
            {ok, S2} = gpio_exp_tca8418:set_pulls([17], none, S1),
            {ok, 2#11111110} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#2E),
            {ok, Pulls} = gpio_exp_tca8418:pulls(S2),
            up = lists:nth(17, Pulls),
            none = lists:nth(18, Pulls)
        end},
        {"a pull-down is unsupported and touches nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            [] = i2c:calls(write_bytes),
            {error, unsupported} = gpio_exp_tca8418:set_pulls([0], down, State),
            [] = i2c:calls(write_bytes)
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"the IC has no polarity register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            [] = i2c:calls(write_bytes),
            {error, unsupported} = gpio_exp_tca8418:polarity(State),
            {error, unsupported} = gpio_exp_tca8418:set_polarity([0], inverted, State),
            {error, unsupported} = gpio_exp_tca8418:set_polarity([0], normal, State),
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
    #{bus => Bus, address => ?ADDRESS, pins => 18, initial => 0}.

%% @private
%% The driver state init/1 returns.
-spec state(term()) -> map().
state(Bus) ->
    {ok, State} = gpio_exp_tca8418:init(env(Bus)),
    State.
