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

-module(gpio_exp_ch32v003_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-define(ADDRESS, 16#24).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init writes the direction mask and nothing else", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, #{dir := 16#FF}} = gpio_exp_ch32v003:init(env(Bus, 16#00)),
            [[Bus, ?ADDRESS, 16#02, <<16#FF>>]] = i2c:calls(write_bytes),
            [] = i2c:calls(read_bytes)
        end},
        {"a silent device answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#02}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_ch32v003:init(env(Bus, 16#00))
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"the first drive writes initial with the driven bit set", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State0 = state(Bus, 16#00),
            {ok, [unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch32v003:driven(State0),
            {ok, State1} = gpio_exp_ch32v003:drive([3], 1, State0),
            [[_, _, 16#02, <<16#FF>>], [_, _, 16#03, <<2#00001000>>]] =
                i2c:calls(write_bytes),
            {ok, [0, 0, 0, 1, 0, 0, 0, 0]} = gpio_exp_ch32v003:driven(State1)
        end},
        {"the first drive bases the other pins on initial", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_ch32v003:drive([0], 1, state(Bus, 16#F0)),
            [[_, _, 16#02, <<16#FF>>], [_, _, 16#03, <<2#11110001>>]] =
                i2c:calls(write_bytes),
            {ok, [1, 0, 0, 0, 1, 1, 1, 1]} = gpio_exp_ch32v003:levels(State1)
        end},
        {"a later drive changes only the given pins in the shadow", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_ch32v003:drive([3], 1, state(Bus, 16#00)),
            {ok, State2} = gpio_exp_ch32v003:drive([4], 1, State1),
            {ok, State3} = gpio_exp_ch32v003:drive([3], 0, State2),
            {ok, [0, 0, 0, 0, 1, 0, 0, 0]} = gpio_exp_ch32v003:driven(State3),
            [
                _,
                [_, _, 16#03, <<2#00001000>>],
                [_, _, 16#03, <<2#00011000>>],
                [_, _, 16#03, <<2#00010000>>]
            ] = i2c:calls(write_bytes)
        end},
        {"a failing write answers the error and keeps the shadow", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} = gpio_exp_ch32v003:drive([3], 1, state(Bus, 16#00)),
            ok = i2c:set_error({Bus, ?ADDRESS, 16#03}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_ch32v003:drive([4], 1, State1),
            {ok, [0, 0, 0, 1, 0, 0, 0, 0]} = gpio_exp_ch32v003:driven(State1),
            ok = i2c:clear_errors()
        end}
    ]).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    gpio_exp_test:with_doubles([
        {"every pin is an output after init", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, Directions} = gpio_exp_ch32v003:directions(state(Bus, 16#00)),
            [output, output, output, output, output, output, output, output] = Directions
        end},
        {"a pin made an input is cleared in the mask", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, State1} =
                gpio_exp_ch32v003:set_directions([7], input, state(Bus, 16#00)),
            [[_, _, 16#02, <<16#FF>>], [_, _, 16#02, <<2#01111111>>]] =
                i2c:calls(write_bytes),
            {ok, [output, output, output, output, output, output, output, input]} =
                gpio_exp_ch32v003:directions(State1)
        end}
    ]).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    gpio_exp_test:with_doubles([
        {"no pulls and no polarity", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus, 16#00),
            {error, unsupported} = gpio_exp_ch32v003:pulls(State),
            {error, unsupported} = gpio_exp_ch32v003:polarity(State),
            {error, unsupported} = gpio_exp_ch32v003:set_pulls([0], up, State),
            {error, unsupported} = gpio_exp_ch32v003:set_polarity([0], inverted, State),
            %% The only write is init's direction mask.
            [_InitWrite] = i2c:calls(write_bytes)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The env a driver is started with, against the bus the test opened and the
%% `initial` bitmap of the configuration.
-spec env(term(), byte()) -> gpio_exp_driver:env().
env(Bus, Initial) ->
    #{bus => Bus, address => ?ADDRESS, pins => 8, initial => Initial}.

%% @private
%% The driver state init/1 returns.
-spec state(term(), byte()) -> map().
state(Bus, Initial) ->
    {ok, State} = gpio_exp_ch32v003:init(env(Bus, Initial)),
    State.
