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

-module(gpio_exp_pca9554_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#20).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads the input port and writes nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<16#00>>),
            {ok, #{}} = gpio_exp_pca9554:init(env(Bus)),
            [[Bus, ?ADDRESS, 16#00, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"a drive is a latch read-modify-write and a config one", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#01, <<2#00010000>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<16#FF>>),
            {ok, #{}} = gpio_exp_pca9554:drive([5], 1, state(Bus)),
            [
                {open, _},
                {read_bytes, [Bus, ?ADDRESS, 16#00, 1]},
                {read_bytes, [Bus, ?ADDRESS, 16#01, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#01, <<2#00110000>>]},
                {read_bytes, [Bus, ?ADDRESS, 16#03, 1]},
                {write_bytes, [Bus, ?ADDRESS, 16#03, <<2#11011111>>]}
            ] = i2c:calls(),
            {ok, 2#00110000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#01),
            {ok, 2#11011111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#03)
        end},
        {"other pins keep their latch bits", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#01, <<2#10101010>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<16#FF>>),
            {ok, #{}} = gpio_exp_pca9554:drive([1], 0, state(Bus)),
            {ok, 2#10101000} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#01),
            {ok, 2#11111101} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#03)
        end},
        {"a failing latch read stops before the config register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#01}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_pca9554:drive([1], 1, state(Bus)),
            [] = i2c:calls(write_bytes),
            ok = i2c:clear_errors()
        end}
    ]).

-spec set_directions_test_() -> [tuple()].
set_directions_test_() ->
    gpio_exp_test:with_doubles([
        {"making a pin an input sets its direction bit, an output clears it", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<2#11011111>>),
            {ok, #{}} = gpio_exp_pca9554:set_directions([5], input, state(Bus)),
            {ok, 2#11111111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#03),
            {ok, S1} = gpio_exp_pca9554:set_directions([5], output, state(Bus)),
            {ok, 2#11011111} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#03),
            {ok, [input, input, input, input, input, output, input, input]} =
                gpio_exp_pca9554:directions(S1)
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"the levels come from the input port", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#00, <<2#10000001>>),
            {ok, [1, 0, 0, 0, 0, 0, 0, 1]} = gpio_exp_pca9554:levels(state(Bus))
        end}
    ]).

-spec driven_test_() -> [tuple()].
driven_test_() ->
    gpio_exp_test:with_doubles([
        {"driven answers the latch of output pins, unknown for inputs", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#01, <<2#00000011>>),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#03, <<2#11111110>>),
            {ok, Driven} = gpio_exp_pca9554:driven(state(Bus)),
            [1, unknown, unknown, unknown, unknown, unknown, unknown, unknown] = Driven
        end}
    ]).

-spec polarity_test_() -> [tuple()].
polarity_test_() ->
    gpio_exp_test:with_doubles([
        {"a pin made to invert has its polarity bit set", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, ?ADDRESS, 16#02, <<16#00>>),
            {ok, #{}} = gpio_exp_pca9554:set_polarity([2], inverted, state(Bus)),
            {ok, 2#00000100} = gpio_exp_i2c:read_reg(Bus, ?ADDRESS, 16#02),
            {ok, [normal, normal, inverted]} = polarity_of(Bus, 3)
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"the family has no pull resistors", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {error, unsupported} = gpio_exp_pca9554:pulls(State),
            {error, unsupported} = gpio_exp_pca9554:set_pulls([0], up, State),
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
    #{bus => Bus, address => ?ADDRESS, pins => 8, initial => 16#FF}.

%% @private
%% The driver state init/1 returns.
-spec state(term()) -> map().
state(Bus) ->
    {ok, State} = gpio_exp_pca9554:init(env(Bus)),
    State.

%% @private
%% The polarity of the first `Count` pins.
-spec polarity_of(term(), non_neg_integer()) -> {ok, [normal | inverted]}.
polarity_of(Bus, Count) ->
    {ok, All} = gpio_exp_pca9554:polarity(state(Bus)),
    {ok, lists:sublist(All, Count)}.
