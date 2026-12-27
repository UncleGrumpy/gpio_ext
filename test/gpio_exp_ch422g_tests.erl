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

-module(gpio_exp_ch422g_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

%% The four fixed addresses of the chip's registers.
-define(ADDR_SET, 16#24).
-define(ADDR_OC, 16#23).
-define(ADDR_IO, 16#38).
-define(ADDR_READ, 16#26).

-spec init_test_() -> [tuple()].
init_test_() ->
    gpio_exp_test:with_doubles([
        {"init reads RD-IO and writes nothing", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, #{}} = gpio_exp_ch422g:init(env(Bus)),
            [[Bus, ?ADDR_READ, 1]] = i2c:calls(read_bytes),
            [] = i2c:calls(write_bytes)
        end},
        {"a silent device answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, ?ADDR_READ}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_ch422g:init(env(Bus))
        end}
    ]).

-spec drive_test_() -> [tuple()].
drive_test_() ->
    gpio_exp_test:with_doubles([
        {"the first IO drive writes WR-SET, then initial with the driven bit", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, _State1} = gpio_exp_ch422g:drive([3], 0, State),
            [
                [Bus, ?ADDR_SET, <<2#00000001>>],
                [Bus, ?ADDR_IO, <<2#11110111>>]
            ] = i2c:calls(write_bytes)
        end},
        {"a later IO drive changes only the given pins of the shadow", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([3], 0, State),
            {ok, _State2} = gpio_exp_ch422g:drive([3], 1, State1),
            [
                [Bus, ?ADDR_SET, <<2#00000001>>],
                [Bus, ?ADDR_IO, <<2#11110111>>],
                [Bus, ?ADDR_IO, <<2#11111111>>]
            ] = i2c:calls(write_bytes)
        end},
        {"the first OC drive writes initial with the driven bit", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, _State1} = gpio_exp_ch422g:drive([9], 0, State),
            [
                [Bus, ?ADDR_OC, <<2#00001101>>]
            ] = i2c:calls(write_bytes)
        end},
        {"driving one of the OC pins writes no WR-SET", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, _State1} = gpio_exp_ch422g:drive([11], 1, State),
            [[Bus, ?ADDR_OC, <<2#00001111>>]] = i2c:calls(write_bytes)
        end},
        {"a failing write answers the error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            ok = i2c:set_error({Bus, ?ADDR_IO}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_ch422g:drive([3], 0, State),
            ok = i2c:clear_errors()
        end},
        {"a failing write leaves the shadow as it was", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {ok, S1} = gpio_exp_ch422g:drive([3], 0, state(Bus)),
            {ok, Levels1} = gpio_exp_ch422g:driven(S1),
            12 = length(Levels1),
            ok = i2c:set_error({Bus, ?ADDR_IO}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_ch422g:drive([3], 1, S1),
            {ok, Levels1} = gpio_exp_ch422g:driven(S1),
            ok = i2c:clear_errors(),
            %% WR-SET and WR-IO of the first drive, plus the failed WR-IO attempt,
            %% all still in the log the stand-in keeps.
            3 = length(i2c:calls(write_bytes)),
            {ok, S2} = gpio_exp_ch422g:drive([3], 1, S1),
            [
                [_, _, _],
                [Bus, ?ADDR_IO, <<2#11110111>>],
                [Bus, ?ADDR_IO, <<2#11111111>>],
                [Bus, ?ADDR_IO, <<2#11111111>>]
            ] = i2c:calls(write_bytes),
            %% Pin 3 is high now; pins 8..11 stay `unknown`, WR-OC was never written.
            {ok, [1, 1, 1, 1, 1, 1, 1, 1, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch422g:driven(S2)
        end},
        {"before any write, every driven level is unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, Levels} = gpio_exp_ch422g:driven(State),
            [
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
                unknown
            ] = Levels
        end},
        {"after an IO drive, pins 8..11 are still unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([3], 0, State),
            {ok, [1, 1, 1, 0, 1, 1, 1, 1, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch422g:driven(State1),
            {ok, [1, 1, 1, 0, 1, 1, 1, 1, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch422g:levels(State1),
            {ok, [
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output
            ]} = gpio_exp_ch422g:directions(State1)
        end},
        {"after an OC drive, pins 0..7 are still unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([9], 0, State),
            {ok, [
                unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown, 1, 0, 1, 1
            ]} =
                gpio_exp_ch422g:driven(State1),
            {ok, [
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
                unknown
            ]} = gpio_exp_ch422g:levels(State1)
        end},
        {"after drives of both ports, every driven level is known", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([0, 9], 0, State),
            {ok, [0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1]} =
                gpio_exp_ch422g:driven(State1)
        end}
    ]).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    gpio_exp_test:with_doubles([
        {"while the IO pins are outputs, the levels answer from the shadow", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([3], 0, State),
            {ok, Levels} = gpio_exp_ch422g:levels(State1),
            [1, 1, 1, 0, 1, 1, 1, 1, unknown, unknown, unknown, unknown] = Levels,
            %% The only read is init's presence check.
            [_InitRead] = i2c:calls(read_bytes)
        end},
        {"while the IO pins are inputs, the levels come from RD-IO", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:set_directions([0, 1], input, State),
            ok = i2c:set_reg(Bus, ?ADDR_READ, 0, <<2#00000010>>),
            {ok, Levels} = gpio_exp_ch422g:levels(State1),
            %% The read answers all eight IO pins, all inputs now; the OC pins
            %% stay unreadable.
            [0, 1, 0, 0, 0, 0, 0, 0, unknown, unknown, unknown, unknown] = Levels
        end},
        {"before any write, every level is unknown", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, Levels} = gpio_exp_ch422g:levels(State),
            [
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
                unknown
            ] = Levels
        end},
        {"the OC pins' actual levels are unknown even once their register was written", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:drive([0, 9], 0, State),
            {ok, [0, 1, 1, 1, 1, 1, 1, 1, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch422g:levels(State1),
            {ok, [0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1]} =
                gpio_exp_ch422g:driven(State1)
        end},
        {"the OC pins stay unknown in the inputs branch too", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, StateDriven} = gpio_exp_ch422g:drive([9], 0, State),
            {ok, State1} = gpio_exp_ch422g:set_directions([0], input, StateDriven),
            ok = i2c:set_reg(Bus, ?ADDR_READ, 0, <<2#00000010>>),
            {ok, [0, 1, 0, 0, 0, 0, 0, 0, unknown, unknown, unknown, unknown]} =
                gpio_exp_ch422g:levels(State1)
        end}
    ]).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    gpio_exp_test:with_doubles([
        {"a direction list with an OC pin is unsupported", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {error, unsupported} =
                gpio_exp_ch422g:set_directions([7, 8], input, State)
        end},
        {"making the IO pins inputs writes WR-SET without IO_OE", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:set_directions([0], input, State),
            [[Bus, ?ADDR_SET, <<2#00000000>>]] = i2c:calls(write_bytes),
            {ok, [
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                input,
                output,
                output,
                output,
                output
            ]} = gpio_exp_ch422g:directions(State1)
        end},
        {"after making the IO pins outputs, every direction is output", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, State1} = gpio_exp_ch422g:set_directions([0], output, State),
            {ok, [
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output,
                output
            ]} = gpio_exp_ch422g:directions(State1)
        end},
        {"before any write, every direction is unknown but the OC pins", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            State = state(Bus),
            {ok, Directions} = gpio_exp_ch422g:directions(State),
            [
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                unknown,
                output,
                output,
                output,
                output
            ] = Directions
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The env a driver is started with, against the bus the test opened.
-spec env(term()) -> gpio_exp_driver:env().
env(Bus) ->
    #{bus => Bus, address => ?ADDR_SET, pins => 12, initial => 16#FFF}.

%% @private
%% The driver state init/1 returns.
-spec state(term()) -> map().
state(Bus) ->
    {ok, State} = gpio_exp_ch422g:init(env(Bus)),
    State.
