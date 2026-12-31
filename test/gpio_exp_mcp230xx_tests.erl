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

-module(gpio_exp_mcp230xx_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#20).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the latch of the MCP23008 and writes nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#0A, <<16#00>>),
            {ok, #{}} = gpio_exp_mcp230xx:init(env(Bus, 8)),
            [[Bus, ?ADDRESS, 16#0A, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"init reads the latch of the MCP23017 with a two-byte transfer", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, #{}} = gpio_exp_mcp230xx:init(env(Bus, 16)),
            [[Bus, ?ADDRESS, 16#14, 2]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"a drive is a latch read-modify-write and an IODIR one", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#14, <<2#00010000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#15, <<16#FF>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<2#11111110>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#01, <<16#FF>>),
            {ok, #{}} = gpio_exp_mcp230xx:drive([0, 8], 1, state(Bus, 16)),
            %% init's two-byte latch read first, then one two-byte transfer per
            %% read and per write, latch pair before the IODIR pair.
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#14, 2]},
                {read_bytes, [Bus, ?ADDRESS, 16#14, 2]},
                {write_bytes, [Bus, ?ADDRESS, 16#14, <<2#00010001, 2#11111111>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#00, 2]},
                {write_bytes, [Bus, ?ADDRESS, 16#00, <<2#11111110, 2#11111110>>]}
            ] = i2c:calls(),
            {ok, <<2#00010001, 2#11111111>>} = gpio_exp_i2c:read_regs(
                Bus, ?ADDRESS, 16#14, 2
            )
        end},
        {"other pins keep their latch bits", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#0A, <<2#10101010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<16#FF>>),
            {ok, #{}} = gpio_exp_mcp230xx:drive([1], 0, state(Bus, 8)),
            {ok, 2#10101000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#0A),
            {ok, 2#11111101} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#00)
        end},
        {"a failing latch read stops before the IODIR register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus, 8),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#0A}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_mcp230xx:drive([1], 1, State),
            [] = i2c:calls(write_bytes),
            ok = i2c:clear_errors()
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels come from GPIO, A then B", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#12, <<2#10000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#13, <<2#00000001>>),
            {ok, Levels} = gpio_exp_mcp230xx:levels(state(Bus, 16)),
            [1, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0] = Levels
        end},
        {"the MCP23008 answers from its GPIO register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#09, <<2#00010000>>),
            {ok, [0, 0, 0, 0, 1, 0, 0, 0]} = gpio_exp_mcp230xx:levels(state(Bus, 8))
        end}
    ]).

-spec set_directions_test_() -> [tuple()].
set_directions_test_() ->
    gpio_exp_test:with_doubles([
        {"making a pin an input sets its IODIR bit, an output clears it", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<2#11011111>>),
            {ok, #{}} = gpio_exp_mcp230xx:set_directions([5], input, state(Bus, 8)),
            {ok, 2#11111111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#00),
            {ok, S1} = gpio_exp_mcp230xx:set_directions([5], output, state(Bus, 8)),
            {ok, 2#11011111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#00),
            {ok, [input, input, input, input, input, output, input, input]} =
                gpio_exp_mcp230xx:directions(S1)
        end},
        {"on the MCP23017 the IODIR pair is read and written as two bytes", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<2#11111011, 2#11111111>>),
            {ok, #{}} = gpio_exp_mcp230xx:set_directions([2], input, state(Bus, 16)),
            {ok, <<2#11111111, 2#11111111>>} = gpio_exp_i2c:read_regs(
                Bus, ?ADDRESS, 16#00, 2
            ),
            {ok, S1} = gpio_exp_mcp230xx:set_directions([10], output, state(Bus, 16)),
            {ok, <<2#11111111, 2#11111011>>} = gpio_exp_i2c:read_regs(
                Bus, ?ADDRESS, 16#00, 2
            ),
            {ok, Directions} = gpio_exp_mcp230xx:directions(S1),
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
                input,
                output,
                input,
                input,
                input,
                input,
                input
            ] =
                Directions
        end}
    ]).

-spec pulls_test_() -> [tuple()].
pulls_test_() ->
    gpio_exp_test:with_doubles([
        {"a pull-up is written to GPPU, a pull-down is unsupported", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus, 8),
            {ok, #{}} = gpio_exp_mcp230xx:set_pulls([2], up, State),
            {ok, 2#00000100} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#06),
            {error, unsupported} = gpio_exp_mcp230xx:set_pulls([3], down, State),
            {error, unsupported} = gpio_exp_mcp230xx:set_pulls([3], none, State),
            {ok, [none, none, up]} = pulls_of(Bus, 3)
        end}
    ]).

-spec polarity_test_() -> [tuple()].
polarity_test_() ->
    gpio_exp_test:with_doubles([
        {"a pin made to invert has its IPOL bit set", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#02, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<16#00>>),
            {ok, #{}} = gpio_exp_mcp230xx:set_polarity([9], inverted, state(Bus, 16)),
            {ok, <<16#00, 2#00000010>>} = gpio_exp_i2c:read_regs(Bus, ?ADDRESS, 16#02, 2)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The env a driver is started with, against the bus the test opened.
-spec env(term(), 8 | 16) -> gpio_exp_driver:env().
env(Bus, Pins) ->
    #{bus => Bus, address => ?ADDRESS, pins => Pins, initial => 16#FFFF}.

%% @private
%% The driver state init/1 returns.
-spec state(term(), 8 | 16) -> map().
state(Bus, Pins) ->
    {ok, State} = gpio_exp_mcp230xx:init(env(Bus, Pins)),
    State.

%% @private
%% The pull of the first `Count` pins.
-spec pulls_of(term(), non_neg_integer()) -> {ok, [gpio_exp_driver:pull()]}.
pulls_of(Bus, Count) ->
    {ok, All} = gpio_exp_mcp230xx:pulls(state(Bus, 8)),
    {ok, lists:sublist(All, Count)}.
