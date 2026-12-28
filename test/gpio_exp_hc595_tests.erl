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

-module(gpio_exp_hc595_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec init_test_() -> [tuple()].
init_test_() ->
    [
        fixture("init drives the lines in role order, clears, latches and enables", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State} = gpio_exp_hc595:init(env(Handle, Lines)),
            Ser = maps:get(ser, Lines),
            Srclk = maps:get(srclk, Lines),
            Rclk = maps:get(rclk, Lines),
            Srclr = maps:get(srclr, Lines),
            Oe = maps:get(oe, Lines),
            ?assertEqual(
                [
                    [Handle, Ser, output],
                    [Handle, Srclk, output],
                    [Handle, Rclk, output],
                    [Handle, Srclr, output],
                    [Handle, Oe, output]
                ],
                gpio:calls(set_direction)
            ),
            ?assertEqual(
                [
                    [Handle, Srclr, 0],
                    [Handle, Srclr, 1],
                    [Handle, Rclk, 0],
                    [Handle, Rclk, 1],
                    [Handle, Oe, 0]
                ],
                gpio:calls(set_level)
            ),
            %% Table 8-1 of SCLS041J: SRCLR low clears the shift register and RCLK
            %% stores the cleared shift register in the storage register.
            ?assertEqual({ok, [0, 0, 0, 0, 0, 0, 0, 0]}, gpio_exp_hc595:driven(State))
        end),
        fixture("init without srclr leaves the shadow unknown", fun() ->
            Handle = open(),
            Lines = #{ser => 2, srclk => 3, rclk => 4, oe => 6},
            {ok, State} = gpio_exp_hc595:init(env(Handle, Lines)),
            Rclk = maps:get(rclk, Lines),
            Oe = maps:get(oe, Lines),
            ?assertEqual(
                [[Handle, Rclk, 0], [Handle, Rclk, 1], [Handle, Oe, 0]],
                gpio:calls(set_level)
            ),
            %% No srclr line clears the shift register, so the shadow is unknown.
            Unknown = {ok, lists:duplicate(8, unknown)},
            ?assertEqual(Unknown, gpio_exp_hc595:driven(State)),
            ?assertEqual(Unknown, gpio_exp_hc595:levels(State))
        end)
    ].

-spec drive_test_() -> [tuple()].
drive_test_() ->
    [
        fixture("a drive sends the byte MSB first and latches it", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State0} = gpio_exp_hc595:init(env(Handle, Lines)),
            Before = length(gpio:calls()),
            {ok, State1} = gpio_exp_hc595:drive([3], 1, State0),
            Ser = maps:get(ser, Lines),
            Srclk = maps:get(srclk, Lines),
            Rclk = maps:get(rclk, Lines),
            %% SCLS041J: pin n is bit n and the last bit sent lands on QA, pin 0.
            %% Byte 2#00001000 is therefore sent MSB first as the SER sequence
            %% 0,0,0,0,1,0,0,0, with an SRCLK pulse after each bit and one RCLK
            %% pulse at the end.
            SerBits = [0, 0, 0, 0, 1, 0, 0, 0],
            Expected =
                lists:append([
                    [
                        {set_level, [Handle, Ser, Bit]},
                        {set_level, [Handle, Srclk, 0]},
                        {set_level, [Handle, Srclk, 1]}
                    ]
                 || Bit <- SerBits
                ]) ++
                    [
                        {set_level, [Handle, Rclk, 0]},
                        {set_level, [Handle, Rclk, 1]}
                    ],
            ?assertEqual(Expected, calls_since(Before)),
            ?assertEqual({ok, [0, 0, 0, 1, 0, 0, 0, 0]}, gpio_exp_hc595:driven(State1))
        end),
        fixture("a second drive sends the whole byte again", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State0} = gpio_exp_hc595:init(env(Handle, Lines)),
            {ok, State1} = gpio_exp_hc595:drive([3], 1, State0),
            Before = length(gpio:calls()),
            {ok, State2} = gpio_exp_hc595:drive([4], 1, State1),
            Ser = maps:get(ser, Lines),
            ?assertEqual([], gpio:calls(read)),
            ?assertEqual(
                [[Handle, Ser, Bit] || Bit <- [0, 0, 0, 1, 1, 0, 0, 0]],
                [Args || {set_level, [_, Line, _] = Args} <- calls_since(Before), Line =:= Ser]
            ),
            ?assertEqual({ok, [0, 0, 0, 1, 1, 0, 0, 0]}, gpio_exp_hc595:driven(State2))
        end),
        fixture("a chain sends chip bytes big-endian with one latch pulse", fun() ->
            Handle = open(),
            Lines = #{ser => 2, srclk => 3, rclk => 4},
            {ok, State0} = gpio_exp_hc595:init(env(Handle, Lines, 2)),
            Before = length(gpio:calls()),
            {ok, State1} = gpio_exp_hc595:drive([8], 1, State0),
            Ser = maps:get(ser, Lines),
            Srclk = maps:get(srclk, Lines),
            Rclk = maps:get(rclk, Lines),
            Calls = calls_since(Before),
            %% SCLS041J: a chain shifts the far chip's byte first, so chip 1's byte
            %% (2#00000001) goes before chip 0's (2#00000000), and one RCLK pulse
            %% after all sixteen SRCLK pulses latches the whole chain.
            ExpectedSer =
                [[Handle, Ser, Bit] || Bit <- [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]],
            ?assertEqual(
                ExpectedSer,
                [Args || {set_level, [_, Line, _] = Args} <- Calls, Line =:= Ser]
            ),
            ?assertEqual(50, length(Calls)),
            ?assertEqual(
                32,
                length([1 || {set_level, [_, Line, _]} <- Calls, Line =:= Srclk])
            ),
            ?assertEqual(
                [{set_level, [Handle, Rclk, 0]}, {set_level, [Handle, Rclk, 1]}],
                lists:nthtail(48, Calls)
            ),
            ?assertEqual(
                {ok, [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0]},
                gpio_exp_hc595:driven(State1)
            )
        end),
        fixture("a failing line write answers the error and keeps the shadow", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State0} = gpio_exp_hc595:init(env(Handle, Lines)),
            {ok, State1} = gpio_exp_hc595:drive([3], 1, State0),
            ok = gpio:set_error({Handle, maps:get(ser, Lines)}, {error, nack}),
            ?assertEqual({error, {gpio_error, nack}}, gpio_exp_hc595:drive([4], 1, State1)),
            ?assertEqual({ok, [0, 0, 0, 1, 0, 0, 0, 0]}, gpio_exp_hc595:driven(State1))
        end)
    ].

-spec levels_test_() -> [tuple()].
levels_test_() ->
    [
        fixture("levels answers the shadow with oe named", fun() ->
            Handle = open(),
            Lines = full_lines(),
            {ok, State} = gpio_exp_hc595:init(env(Handle, Lines)),
            ?assertEqual({ok, [0, 0, 0, 0, 0, 0, 0, 0]}, gpio_exp_hc595:levels(State))
        end),
        fixture("levels answers unknown without oe until the first drive", fun() ->
            Handle = open(),
            Lines = #{ser => 2, srclk => 3, rclk => 4, srclr => 5},
            {ok, State0} = gpio_exp_hc595:init(env(Handle, Lines)),
            Unknown = {ok, lists:duplicate(8, unknown)},
            ?assertEqual(Unknown, gpio_exp_hc595:levels(State0)),
            {ok, State1} = gpio_exp_hc595:drive([3], 1, State0),
            ?assertEqual({ok, [0, 0, 0, 1, 0, 0, 0, 0]}, gpio_exp_hc595:levels(State1))
        end)
    ].

-spec directions_test_() -> [tuple()].
directions_test_() ->
    fixture("every pin is an output", fun() ->
        Handle = open(),
        Lines = full_lines(),
        {ok, State} = gpio_exp_hc595:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({ok, lists:duplicate(8, output)}, gpio_exp_hc595:directions(State)),
        ?assertEqual(Before, length(gpio:calls()))
    end).

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    fixture("no pulls, no polarity and no per-pin direction", fun() ->
        Handle = open(),
        Lines = full_lines(),
        {ok, State} = gpio_exp_hc595:init(env(Handle, Lines)),
        Before = length(gpio:calls()),
        ?assertEqual({error, unsupported}, gpio_exp_hc595:pulls(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc595:polarity(State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc595:set_pulls([0], up, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc595:set_polarity([0], inverted, State)),
        ?assertEqual({error, unsupported}, gpio_exp_hc595:set_directions([0], input, State)),
        ?assertEqual(Before, length(gpio:calls()))
    end).

-spec tree_test_() -> [tuple()].
tree_test_() ->
    fixture("the tree owns the gpio port and closes it on stop", fun() ->
        gpio:on_close(self()),
        Lines = #{ser => 13, srclk => 12, rclk => 14, srclr => 15, oe => 16},
        {ok, Supervisor} =
            gpio_exp:start_link(#{
                gpio => #{},
                expanders => [#{ic => hc595, name => lamps, lines => Lines}]
            }),
        try
            [_Handle] = gpio:opened(),
            ok = gpio_exp:write(lamps, 3, high),
            ?assertEqual(
                {ok, [low, low, low, high, low, low, low, low]},
                gpio_exp:read(lamps)
            )
        after
            ok = gpio_exp:stop(Supervisor)
        end,
        %% The transport owner closes the port asynchronously after the supervisor ends.
        receive
            {gpio_closed, _} -> ok
        after 5000 -> erlang:error(stop_timeout)
        end,
        ?assertEqual([], gpio:opened())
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
%% All five lines of the 74HC595, with distinct GPIO numbers.
-spec full_lines() -> map().
full_lines() ->
    #{ser => 2, srclk => 3, rclk => 4, srclr => 5, oe => 6}.

%% @private
%% Every gpio call logged since the first `Count` entries.
-spec calls_since(non_neg_integer()) -> [{atom(), [term()]}].
calls_since(Count) ->
    lists:nthtail(Count, gpio:calls()).
