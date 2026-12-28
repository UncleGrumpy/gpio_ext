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

-module(gpio_exp_hc164_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec init_test_() -> [tuple()].
init_test_() ->
    [
        fixture("init without clr writes no level and only sets directions", fun() ->
            Handle = open(),
            Lines = #{data => 2, clk => 3},
            {ok, State} = gpio_exp_hc164:init(env(Handle, Lines)),
            Data = maps:get(data, Lines),
            Clk = maps:get(clk, Lines),
            ?assertEqual(
                [[Handle, Data, output], [Handle, Clk, output]],
                gpio:calls(set_direction)
            ),
            ?assertEqual([], gpio:calls(set_level)),
            Unknown = {ok, lists:duplicate(8, unknown)},
            ?assertEqual(Unknown, gpio_exp_hc164:driven(State)),
            ?assertEqual(Unknown, gpio_exp_hc164:levels(State))
        end),
        fixture("init with clr pulses it once and clears the shadow", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State} = gpio_exp_hc164:init(env(Handle, Lines)),
            Data = maps:get(data, Lines),
            Clk = maps:get(clk, Lines),
            Clr = maps:get(clr, Lines),
            ?assertEqual(
                [
                    [Handle, Data, output],
                    [Handle, Clk, output],
                    [Handle, Clr, output]
                ],
                gpio:calls(set_direction)
            ),
            %% Table 1 of SCLS115G: CLR low clears the shift register.
            ?assertEqual([[Handle, Clr, 0], [Handle, Clr, 1]], gpio:calls(set_level)),
            ?assertEqual({ok, [0, 0, 0, 0, 0, 0, 0, 0]}, gpio_exp_hc164:driven(State))
        end),
        fixture("init refuses a chip chain", fun() ->
            Handle = open(),
            Lines = #{data => 2, clk => 3},
            ?assertEqual(
                {error, {invalid_value, chips, 2}},
                gpio_exp_hc164:init(env(Handle, Lines, 2))
            ),
            ?assertEqual([], gpio:calls(set_direction)),
            ?assertEqual([], gpio:calls(set_level))
        end)
    ].

-spec drive_test_() -> [tuple()].
drive_test_() ->
    fixture("a drive sends the byte MSB first with eight clock pulses and no latch", fun() ->
        Handle = open(),
        Lines = full_lines(),
        {ok, State0} = gpio_exp_hc164:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        {ok, State1} = gpio_exp_hc164:drive([3], 1, State0),
        Data = maps:get(data, Lines),
        Clk = maps:get(clk, Lines),
        %% SCLS115G: pin n is bit n and the last bit sent lands on the last stage,
        %% pin 0. Byte 2#00001000 goes out MSB first as the data sequence
        %% 0,0,0,0,1,0,0,0, with a clk pulse after each bit.
        %%
        %% The 74HC164 has no storage register: every rising clock edge moves the
        %% outputs, so the byte is visible on the pins in the middle of the write.
        %% The driver does not hide that, and the byte sent is the whole state every
        %% time.
        DataBits = [0, 0, 0, 0, 1, 0, 0, 0],
        Expected =
            lists:append([
                [
                    {set_level, [Handle, Data, Bit]},
                    {set_level, [Handle, Clk, 0]},
                    {set_level, [Handle, Clk, 1]}
                ]
             || Bit <- DataBits
            ]),
        %% Exactly eight clk pulses and no call on any latch line.
        ?assertEqual(Expected, calls_since(Before)),
        ?assertEqual({ok, [0, 0, 0, 1, 0, 0, 0, 0]}, gpio_exp_hc164:driven(State1)),
        ?assertEqual({ok, [0, 0, 0, 1, 0, 0, 0, 0]}, gpio_exp_hc164:levels(State1))
    end).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    fixture("every pin is an output", fun() ->
        Handle = open(),
        Lines = full_lines(),
        {ok, State} = gpio_exp_hc164:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({ok, lists:duplicate(8, output)}, gpio_exp_hc164:directions(State)),
        ?assertEqual(Before, length(gpio:calls()))
    end).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    fixture("no pulls, no polarity and no per-pin direction", fun() ->
        Handle = open(),
        Lines = full_lines(),
        {ok, State} = gpio_exp_hc164:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({error, unsupported}, gpio_exp_hc164:pulls(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc164:polarity(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc164:set_pulls([0], up, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc164:set_polarity([0], inverted, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc164:set_directions([0], input, State)),
        ?assertEqual(Before, length(gpio:calls()))
    end).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Runs one test with a fresh `gpio` double, torn down afterwards.
-spec fixture(string(), fun(() -> any())) -> tuple().
fixture(Name, Fun) ->
    {setup, fun setup/0, fun cleanup/1, fun(_State) -> {Name, Fun} end}.

%% @private
-spec setup() -> ok.
setup() ->
    gpio:reset().

%% @private
-spec cleanup(term()) -> ok.
cleanup(_State) ->
    case ets:info(gpio_exp_gpio_double) of
        undefined -> ok;
        _ -> ets:delete(gpio_exp_gpio_double)
    end,
    ok.

%% @private
%% Opens the gpio handle the driver env carries.
-spec open() -> term().
open() ->
    {ok, Handle} = gpio_exp_gpio:open(#{}),
    Handle.

%% @private
%% The env a driver is started with for a single chip.
-spec env(term(), map()) -> gpio_exp_driver:env().
env(Handle, Lines) ->
    #{bus => Handle, lines => Lines, pins => 8, initial => 0, chips => 1}.

%% @private
%% The env a driver is started with for `Chips` chips, for the refusal test.
-spec env(term(), map(), pos_integer()) -> gpio_exp_driver:env().
env(Handle, Lines, Chips) ->
    #{bus => Handle, lines => Lines, pins => 8 * Chips, initial => 0, chips => Chips}.

%% @private
%% All three lines of the 74HC164, with distinct GPIO numbers.
-spec full_lines() -> map().
full_lines() ->
    #{data => 2, clk => 3, clr => 4}.

%% @private
%% Every gpio call logged since the first `Count` entries.
-spec calls_since(non_neg_integer()) -> [{atom(), [term()]}].
calls_since(Count) ->
    lists:nthtail(Count, gpio:calls()).
