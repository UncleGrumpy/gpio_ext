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

-module(gpio_exp_hc165_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec init_test_() -> [tuple()].
init_test_() ->
    fixture("init makes clk and load outputs and data an input, driving nothing", fun() ->
        Handle = open(),
        Lines = hc165_lines(),
        {ok, _State} = gpio_exp_hc165:init(env(Handle, Lines)),
        Clk = maps:get(clk, Lines),
        Load = maps:get(load, Lines),
        Data = maps:get(data, Lines),
        ?assertEqual(
            [
                [Handle, Clk, output],
                [Handle, Load, output],
                [Handle, Data, input]
            ],
            gpio:calls(set_direction)
        ),
        ?assertEqual([], gpio:calls(set_level)),
        ?assertEqual([], gpio:calls(read))
    end).

-spec levels_test_() -> [tuple()].
levels_test_() ->
    [
        fixture(
            "levels pulses load once, reads before the first clock, then clocks and reads", fun() ->
                Handle = open(),
                Lines = hc165_lines(),
                {ok, State} = gpio_exp_hc165:init(env(Handle, Lines)),
                Before = length(gpio:calls()),
                {ok, _Levels} = gpio_exp_hc165:levels(State),
                Data = maps:get(data, Lines),
                Clk = maps:get(clk, Lines),
                Load = maps:get(load, Lines),
                %% SCLS116H section 8.1: load is asynchronous and overriding, and data
                %% shifts toward QH on rising edges. The first read is before any clock
                %% pulse; the remaining seven reads each follow a clock pulse.
                Expected =
                    [
                        {set_level, [Handle, Load, 0]},
                        {set_level, [Handle, Load, 1]},
                        {read, [Handle, Data]}
                    ] ++
                        lists:append([
                            [
                                {set_level, [Handle, Clk, 0]},
                                {set_level, [Handle, Clk, 1]},
                                {read, [Handle, Data]}
                            ]
                         || _ <- lists:seq(1, 7)
                        ]),
                ?assertEqual(Expected, calls_since(Before)),
                ?assertEqual(8, length(gpio:calls(read)))
            end
        ),
        fixture("pin 7 gets input H from the first read and pin 0 input A from the last", fun() ->
            Handle = open(),
            %% The double stores one level per line and models no edges, so data and
            %% clk share one line. The first read, before any clock, sees the low put
            %% there and reports it on pin 7 (input H). The seven reads after the
            %% driver's own clock pulses see the high those pulses left on the line
            %% and report it on pins 6 down to 0 (inputs G down to A). No real board
            %% wires data and clk to the same line.
            Lines = #{data => 2, clk => 2, load => 4},
            {ok, State} = gpio_exp_hc165:init(env(Handle, Lines)),
            ok = gpio:put(Handle, 2, low),
            %% SCLS116H: pin 0 is input A, pin 7 is input H; QH shifts out H first.
            ?assertEqual(
                {ok, [1, 1, 1, 1, 1, 1, 1, 0]},
                gpio_exp_hc165:levels(State)
            )
        end),
        fixture("a two-chip chain reads sixteen inputs with fifteen clock pulses", fun() ->
            Handle = open(),
            Lines = #{data => 2, clk => 2, load => 4},
            {ok, State} = gpio_exp_hc165:init(env(Handle, Lines, 2)),
            ok = gpio:put(Handle, 2, low),
            Before = length(gpio:calls()),
            {ok, Levels} = gpio_exp_hc165:levels(State),
            Calls = calls_since(Before),
            ?assertEqual(16, length(gpio:calls(read))),
            ?assertEqual(
                15,
                length([1 || {set_level, [_, Line, 0]} <- Calls, Line =:= 2])
            ),
            ?assertEqual(
                30,
                length([1 || {set_level, [_, Line, _]} <- Calls, Line =:= 2])
            ),
            ?assertEqual(
                2,
                length([1 || {set_level, [_, Line, _]} <- Calls, Line =:= 4])
            ),
            %% SCLS116H section 9.1: a chain feeds QH to the next SER, so the second
            %% eight reads are chip 1's inputs on pins 8..15. Only the very first
            %% read is low here; every later one follows a clock that left the shared
            %% line high.
            ?assertEqual([1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 1, 1, 1, 1, 1, 1], Levels)
        end)
    ].

-spec driven_test_() -> [tuple()].
driven_test_() ->
    fixture("driven is unknown for every pin and drive is unsupported", fun() ->
        Handle = open(),
        Lines = hc165_lines(),
        {ok, State1} = gpio_exp_hc165:init(env(Handle, Lines)),
        {ok, State2} = gpio_exp_hc165:init(env(Handle, Lines, 2)),
        ?assertEqual({ok, lists:duplicate(8, unknown)}, gpio_exp_hc165:driven(State1)),
        ?assertEqual({ok, lists:duplicate(16, unknown)}, gpio_exp_hc165:driven(State2)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:drive([0], 1, State1)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:drive([8], 1, State2))
    end).

-spec directions_test_() -> [tuple()].
directions_test_() ->
    fixture("every pin is an input", fun() ->
        Handle = open(),
        Lines = hc165_lines(),
        {ok, State} = gpio_exp_hc165:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({ok, lists:duplicate(8, input)}, gpio_exp_hc165:directions(State)),
        ?assertEqual(Before, length(gpio:calls()))
    end).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    fixture("no pulls, no polarity and no per-pin direction", fun() ->
        Handle = open(),
        Lines = hc165_lines(),
        {ok, State} = gpio_exp_hc165:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:pulls(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:polarity(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:set_pulls([0], up, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:set_polarity([0], inverted, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc165:set_directions([0], output, State)),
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
    env(Handle, Lines, 1).

%% @private
%% The env a driver is started with for `Chips` chained chips.
-spec env(term(), map(), pos_integer()) -> gpio_exp_driver:env().
env(Handle, Lines, Chips) ->
    #{bus => Handle, lines => Lines, pins => 8 * Chips, initial => 0, chips => Chips}.

%% @private
%% The three lines of the 74HC165, with distinct GPIO numbers.
-spec hc165_lines() -> map().
hc165_lines() ->
    #{data => 2, clk => 3, load => 4}.

%% @private
%% Every gpio call logged since the first `Count` entries.
-spec calls_since(non_neg_integer()) -> [{atom(), [term()]}].
calls_since(Count) ->
    lists:nthtail(Count, gpio:calls()).
