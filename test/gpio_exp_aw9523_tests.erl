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

-module(gpio_exp_aw9523_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#58).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the ID register and writes nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#10, <<16#23>>),
            {ok, #{}} = gpio_exp_aw9523:init(env(Bus)),
            [[Bus, ?ADDRESS, 16#10, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"a chip that answers with another ID is refused", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#10, <<16#42>>),
            {error, {bad_chip_id, 16#42}} = gpio_exp_aw9523:init(env(Bus))
        end},
        {"a silent device answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#10}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_aw9523:init(env(Bus))
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"a drive is an output read-modify-write and a config one", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#02, <<2#00000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<2#00000000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#04, <<2#00000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#05, <<16#FF>>),
            {ok, #{}} = gpio_exp_aw9523:drive([0, 8], 1, State),
            %% The output read-modify-writes of both ports first, then the
            %% configuration ones: level before direction for every pin.
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#10, 1]},
                {read_bytes, [Bus, ?ADDRESS, 16#02, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#02, <<2#00000001>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#03, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#03, <<2#00000001>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#04, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#04, <<2#00000000>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#05, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#05, <<2#11111110>>]}
            ] = i2c:calls()
        end},
        {"other pins keep their output bits", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#02, <<2#10101010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#04, <<16#FF>>),
            {ok, #{}} = gpio_exp_aw9523:drive([1], 0, State),
            {ok, 2#10101000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#02),
            {ok, 2#11111101} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#04)
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels come from the input ports, one two-byte read", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<2#10000001>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#01, <<2#00000001>>),
            {ok, Levels} = gpio_exp_aw9523:levels(State),
            [1, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0] = Levels
        end}
    ]).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    gpio_exp_test:with_doubles([
        {"a pin made an input has its config bit set", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#04, <<16#00>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#05, <<16#00>>),
            {ok, #{}} = gpio_exp_aw9523:set_directions([9], input, State),
            {ok, <<16#00, 2#00000010>>} =
                gpio_exp_i2c:read_regs(Bus, ?ADDRESS, 16#04, 2),
            {ok, Directions} = gpio_exp_aw9523:directions(State),
            [
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                input,
                output,
                output,
                output,
                output,
                output,
                output
            ] =
                Directions
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"no pulls and no polarity", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {error, unsupported} = gpio_exp_aw9523:pulls(State),
            {error, unsupported} = gpio_exp_aw9523:polarity(State),
            {error, unsupported} = gpio_exp_aw9523:set_pulls([0], up, State),
            {error, unsupported} = gpio_exp_aw9523:set_polarity([0], inverted, State),
            [_InitRead] = i2c:calls(read_bytes),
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
    #{bus => Bus, address => ?ADDRESS, pins => 16, initial => 16#FFFF}.

%% @private
%% The driver state init/1 returns: the ID register answers as the chip's.
-spec state(term()) -> map().
state(Bus) ->
    ok = i2c:set_reg(Bus, ?ADDRESS, 16#10, <<16#23>>),
    {ok, State} = gpio_exp_aw9523:init(env(Bus)),
    State.
