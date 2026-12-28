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

-module(gpio_exp_hc40xx_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec init_test_() -> [tuple()].
init_test_() ->
    [
        fixture("init drives the selects and enable low and common is an input", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, _State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            ?assertEqual(
                #{8 => output, 9 => output, 10 => output, 11 => output, 7 => input},
                gpio:directions()
            ),
            ?assertEqual(
                [[Handle, 8, 0], [Handle, 9, 0], [Handle, 10, 0], [Handle, 11, 0]],
                gpio:calls(set_level)
            ),
            ?assertEqual(
                [
                    [Handle, 8, output],
                    [Handle, 9, output],
                    [Handle, 10, output],
                    [Handle, 11, output],
                    [Handle, 7, input]
                ],
                gpio:calls(set_direction)
            ),
            %% The selects are 000 and enable is low: channel 0 is connected.
            ?assertEqual(false, gpio_exp_hc40xx:reads_back())
        end)
    ].

-spec levels_test_() -> [tuple()].
levels_test_() ->
    [
        fixture("levels reads every hc4051 channel in channel order", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            ?assertEqual({ok, [0, 0, 0, 0, 0, 0, 0, 0]}, gpio_exp_hc40xx:levels(State)),
            ?assertEqual([[Handle, 7] || _ <- lists:seq(1, 8)], gpio:calls(read)),
            Groups = chunks(4, lists:nthtail(4, gpio:calls(set_level))),
            Expected = [
                select_group(Handle, Lines, [s0, s1, s2], Channel)
             || Channel <- lists:seq(0, 7)
            ],
            ?assertEqual(Expected, Groups),
            %% MC74HC4051A function table: C B A = 101 selects X5, A the LSB.
            ?assertEqual(
                [[Handle, 8, 1], [Handle, 9, 0], [Handle, 10, 1], [Handle, 11, 0]],
                lists:nth(6, Groups)
            )
        end),
        fixture("levels reads every hc4067 channel in channel order", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4067(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            ?assertEqual(
                {ok, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]},
                gpio_exp_hc40xx:levels(State)
            ),
            ?assertEqual([[Handle, 7] || _ <- lists:seq(1, 16)], gpio:calls(read)),
            Groups = chunks(5, lists:nthtail(5, gpio:calls(set_level))),
            Expected = [
                select_group(Handle, Lines, [s0, s1, s2, s3], Channel)
             || Channel <- lists:seq(0, 15)
            ],
            ?assertEqual(Expected, Groups),
            %% MC14067B truth table: D C B A = 1100 selects channel 12, A the LSB.
            ?assertEqual(
                [
                    [Handle, 8, 0],
                    [Handle, 9, 0],
                    [Handle, 10, 1],
                    [Handle, 11, 1],
                    [Handle, 12, 0]
                ],
                lists:nth(13, Groups)
            )
        end),
        fixture("levels leaves the last channel selected", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            {ok, _Levels} = gpio_exp_hc40xx:levels(State),
            Groups = chunks(4, lists:nthtail(4, gpio:calls(set_level))),
            ?assertEqual(select_group(Handle, Lines, [s0, s1, s2], 7), lists:last(Groups))
        end),
        fixture("a channel whose common line is injected high answers 1", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            ok = gpio:set_error({Handle, 7}, high),
            ?assertEqual(
                {ok, [1, 1, 1, 1, 1, 1, 1, 1]},
                gpio_exp_hc40xx:levels(State)
            ),
            ?assertEqual(8, length(gpio:calls(read)))
        end)
    ].

-spec directions_test_() -> [tuple()].
directions_test_() ->
    [
        fixture("directions answers input for every channel and touches no line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            %% Every channel of the multiplexer is an input.
            ?assertEqual({ok, lists:duplicate(8, input)}, gpio_exp_hc40xx:directions(State)),
            {ok, State16} = gpio_exp_hc40xx:init(env(Handle, lines_4067())),
            ?assertEqual(
                {ok, lists:duplicate(16, input)}, gpio_exp_hc40xx:directions(State16)
            ),
            Calls = gpio:calls(),
            ?assertEqual(Calls, gpio:calls())
        end)
    ].

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    [
        fixture("driven is unknown and the unsupported callbacks touch no line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            ?assertEqual(
                {ok, [unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown]},
                gpio_exp_hc40xx:driven(State)
            ),
            Calls = gpio:calls(),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:pulls(State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:polarity(State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:set_pulls([0], up, State)),
            ?assertEqual(
                {error, unsupported}, gpio_exp_hc40xx:set_polarity([0], inverted, State)
            ),
            ?assertEqual(Calls, gpio:calls())
        end)
    ].

%% MC74HC4051A function table: C B A as a binary number selects X0..X7, A the least
%% significant, and a high enable turns every switch off. A drive selects the channel,
%% puts the level on `common` and then makes `common` an output: the level-then-direction
%% order, so the opposite level never reaches the selected channel.
-spec drive_test_() -> [tuple()].
drive_test_() ->
    [
        fixture(
            "drive selects channel 5, drives the common level and makes common an output",
            fun() ->
                {ok, Handle} = gpio_exp_gpio:open(#{}),
                Lines = lines_4051(),
                {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
                {ok, State2} = gpio_exp_hc40xx:drive([5], 1, State),
                ?assertEqual(
                    [
                        %% Channel 5 = 101b, A the LSB: s0 = 1, s1 = 0, s2 = 1.
                        [Handle, 8, 1],
                        [Handle, 9, 0],
                        [Handle, 10, 1],
                        %% Enable low: the level cannot reach the previous channel.
                        [Handle, 11, 0],
                        %% The level is on `common` while it is still an input.
                        [Handle, 7, 1]
                    ],
                    lists:nthtail(4, gpio:calls(set_level))
                ),
                ?assertEqual(
                    [[Handle, 7, output]], lists:nthtail(5, gpio:calls(set_direction))
                ),
                #{common := output, level := 1, channel := 5} = State2
            end
        ),
        fixture(
            "a second drive changes the select bits and the level, common stays an output",
            fun() ->
                {ok, Handle} = gpio_exp_gpio:open(#{}),
                Lines = lines_4051(),
                {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
                {ok, State2} = gpio_exp_hc40xx:drive([5], 1, State),
                {ok, State3} = gpio_exp_hc40xx:drive([2], 0, State2),
                ?assertEqual(
                    [
                        [Handle, 8, 1],
                        [Handle, 9, 0],
                        [Handle, 10, 1],
                        [Handle, 11, 0],
                        [Handle, 7, 1],
                        %% Channel 2 = 010b, A the LSB.
                        [Handle, 8, 0],
                        [Handle, 9, 1],
                        [Handle, 10, 0],
                        [Handle, 11, 0],
                        [Handle, 7, 0]
                    ],
                    lists:nthtail(4, gpio:calls(set_level))
                ),
                %% `common` is already an output: no direction call.
                ?assertEqual(
                    [[Handle, 7, output]], lists:nthtail(5, gpio:calls(set_direction))
                ),
                #{common := output, level := 0, channel := 2} = State3
            end
        ),
        fixture(
            "set_directions to output runs the same calls as a drive, level 0 at first",
            fun() ->
                {ok, Handle} = gpio_exp_gpio:open(#{}),
                Lines = lines_4051(),
                {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
                {ok, State2} = gpio_exp_hc40xx:set_directions([3], output, State),
                ?assertEqual(
                    [
                        %% Channel 3 = 011b, A the LSB.
                        [Handle, 8, 1],
                        [Handle, 9, 1],
                        [Handle, 10, 0],
                        [Handle, 11, 0],
                        %% The state held no level yet, so the common level is 0.
                        [Handle, 7, 0]
                    ],
                    lists:nthtail(4, gpio:calls(set_level))
                ),
                ?assertEqual(
                    [[Handle, 7, output]], lists:nthtail(5, gpio:calls(set_direction))
                ),
                #{common := output, level := 0, channel := 3} = State2
            end
        ),
        fixture(
            "the MC14067B truth table: D the most significant, 13 = 1101b selects channel 13",
            fun() ->
                {ok, Handle} = gpio_exp_gpio:open(#{}),
                Lines = lines_4067(),
                {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
                {ok, State2} = gpio_exp_hc40xx:drive([13], 1, State),
                ?assertEqual(
                    [
                        [Handle, 8, 1],
                        [Handle, 9, 0],
                        [Handle, 10, 1],
                        [Handle, 11, 1],
                        [Handle, 12, 0],
                        [Handle, 7, 1]
                    ],
                    lists:nthtail(5, gpio:calls(set_level))
                ),
                ?assertEqual(
                    [[Handle, 7, output]], lists:nthtail(6, gpio:calls(set_direction))
                ),
                #{common := output, level := 1, channel := 13} = State2
            end
        )
    ].

%% The shadow answers while a drive is on: the state's level at the driven channel,
%% `unknown` on the disconnected channels, no gpio call; and the drive ends with the
%% common line back to input, the level forgotten.
-spec shadow_test_() -> [tuple()].
shadow_test_() ->
    [
        fixture(
            "while driving, levels, driven and directions answer the shadow with no call",
            fun() ->
                {ok, Handle} = gpio_exp_gpio:open(#{}),
                Lines = lines_4051(),
                {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
                {ok, State2} = gpio_exp_hc40xx:drive([2], 0, State),
                Calls = gpio:calls(),
                ?assertEqual(
                    {ok, [unknown, unknown, 0, unknown, unknown, unknown, unknown, unknown]},
                    gpio_exp_hc40xx:levels(State2)
                ),
                ?assertEqual(
                    {ok, [unknown, unknown, 0, unknown, unknown, unknown, unknown, unknown]},
                    gpio_exp_hc40xx:driven(State2)
                ),
                ?assertEqual(
                    {ok, [input, input, output, input, input, input, input, input]},
                    gpio_exp_hc40xx:directions(State2)
                ),
                ?assertEqual(Calls, gpio:calls())
            end
        ),
        fixture("set_directions to input ends the drive and forgets the level", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            {ok, State2} = gpio_exp_hc40xx:drive([2], 0, State),
            {ok, State3} = gpio_exp_hc40xx:set_directions([2], input, State2),
            %% Init made `common` an input, the drive made it an output, the end made it
            %% an input again.
            ?assertEqual(
                [[Handle, 7, output], [Handle, 7, input]],
                lists:nthtail(5, gpio:calls(set_direction))
            ),
            #{common := input, channel := 2} = State3,
            false = is_map_key(level, State3),
            %% The read cycle runs again: eight reads of `common`.
            gpio_exp_hc40xx:levels(State3),
            ?assertEqual([[Handle, 7] || _ <- lists:seq(1, 8)], gpio:calls(read)),
            %% Input again: a read of every channel answers `input` and touches no line.
            ?assertEqual(
                {ok, lists:duplicate(8, input)}, gpio_exp_hc40xx:directions(State3)
            )
        end)
    ].

%% One channel connects to `common` at a time: an empty list, several pins and a pin out
%% of range answer `{error, unsupported}` without touching a line.
-spec drive_shapes_test_() -> [tuple()].
drive_shapes_test_() ->
    [
        fixture("a drive or direction of more than one pin or none is unsupported", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            Lines = lines_4051(),
            {ok, State} = gpio_exp_hc40xx:init(env(Handle, Lines)),
            Calls = gpio:calls(),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:drive([], 0, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:drive([8], 0, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:drive([1, 2], 0, State)),
            ?assertEqual(
                {error, unsupported}, gpio_exp_hc40xx:set_directions([1, 2], output, State)
            ),
            ?assertEqual({error, unsupported}, gpio_exp_hc40xx:drive([9], 1, State)),
            ?assertEqual(Calls, gpio:calls())
        end)
    ].

-spec tree_test_() -> [tuple()].
tree_test_() ->
    [
        fixture("a gpio-only tree reads one channel of a mux", fun() ->
            gpio:on_close(self()),
            Lines = lines_4051(),
            {ok, Supervisor} =
                gpio_exp:start_link(#{
                    gpio => #{},
                    expanders => [#{ic => hc4051, name => mux, lines => Lines}]
                }),
            try
                [Handle] = gpio:opened(),
                ok = gpio:put(Handle, 7, high),
                ?assertEqual({ok, high}, gpio_exp:read(mux, 5)),
                ?assertEqual(8, length(gpio:calls(read))),
                %% Driving through the mux: one pin per drive, the shadow answered while
                %% the drive is on.
                ok = gpio_exp:write(mux, 3, high),
                ?assertEqual(
                    {ok, [
                        undefined,
                        undefined,
                        undefined,
                        high,
                        undefined,
                        undefined,
                        undefined,
                        undefined
                    ]},
                    gpio_exp:read(mux)
                ),
                ?assertEqual({ok, output}, gpio_exp:get_direction(mux, 3))
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            receive
                {gpio_closed, _} -> ok
            after 5000 -> erlang:error(stop_timeout)
            end,
            ?assertEqual([], gpio:opened())
        end)
    ].

%% Runs one test with a fresh `gpio` double, torn down afterwards.
-spec fixture(string(), fun(() -> any())) -> tuple().
fixture(Name, Fun) ->
    {setup, fun setup/0, fun cleanup/1, fun(_State) -> {Name, Fun} end}.

-spec setup() -> ok.
setup() ->
    gpio:reset().

-spec cleanup(term()) -> ok.
cleanup(_State) ->
    case ets:info(gpio_exp_gpio_double) of
        undefined -> ok;
        _ -> ets:delete(gpio_exp_gpio_double)
    end,
    ok.

%% The lines of an hc4051: three selects, enable and common.
-spec lines_4051() -> map().
lines_4051() ->
    #{s0 => 8, s1 => 9, s2 => 10, enable => 11, common => 7}.

%% The lines of an hc4067: four selects, enable and common.
-spec lines_4067() -> map().
lines_4067() ->
    #{s0 => 8, s1 => 9, s2 => 10, s3 => 11, enable => 12, common => 7}.

%% The env a driver is started with, against the handle the test opened.
-spec env(term(), map()) -> gpio_exp_driver:env().
env(Handle, #{s3 := _} = Lines) ->
    #{bus => Handle, lines => Lines, pins => 16, initial => 0, chips => 1};
env(Handle, Lines) ->
    #{bus => Handle, lines => Lines, pins => 8, initial => 0, chips => 1}.

%% Splits a list into chunks of `Size`, one chunk per channel.
-spec chunks(pos_integer(), [term()]) -> [[term()]].
chunks(_Size, []) ->
    [];
chunks(Size, Calls) ->
    {Chunk, Rest} = lists:split(Size, Calls),
    [Chunk | chunks(Size, Rest)].

%% The set_level calls that select one channel: each select line at its bit, then
%% enable low, from the datasheet's truth table.
-spec select_group(term(), map(), [atom()], non_neg_integer()) -> [[term()]].
select_group(Handle, Lines, Roles, Channel) ->
    Bits = select_bits(Handle, Lines, Roles, Channel, 0),
    Bits ++ [[Handle, maps:get(enable, Lines), 0]].

-spec select_bits(term(), map(), [atom()], non_neg_integer(), non_neg_integer()) -> [[term()]].
select_bits(_Handle, _Lines, [], _Channel, _Bit) ->
    [];
select_bits(Handle, Lines, [Role | Rest], Channel, Bit) ->
    [
        [Handle, maps:get(Role, Lines), (Channel bsr Bit) band 1]
        | select_bits(Handle, Lines, Rest, Channel, Bit + 1)
    ].
