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

-module(gpio_exp_hc138_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec init_test_() -> [tuple()].
init_test_() ->
    [
        fixture("init drives a, b and c low and channel 0 is selected", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, State} = gpio_exp_hc138:init(env(Handle)),
            ?assertEqual(#{1 => output, 2 => output, 3 => output}, gpio:directions()),
            ?assertEqual(
                [[Handle, 1, 0], [Handle, 2, 0], [Handle, 3, 0]],
                gpio:calls(set_level)
            ),
            ?assertEqual(
                [[Handle, 1, output], [Handle, 2, output], [Handle, 3, output]],
                gpio:calls(set_direction)
            ),
            %% Y0 is low and Y1..Y7 are high; no line is read.
            ?assertEqual(
                {ok, [0, 1, 1, 1, 1, 1, 1, 1]},
                gpio_exp_hc138:levels(State)
            ),
            ?assertEqual(
                {ok, [0, 1, 1, 1, 1, 1, 1, 1]},
                gpio_exp_hc138:driven(State)
            ),
            ?assertEqual([], gpio:calls(read)),
            ?assertEqual(false, gpio_exp_hc138:reads_back())
        end)
    ].

-spec drive_test_() -> [tuple()].
drive_test_() ->
    [
        fixture("drive of pin 5 at low puts 101 on c b a and selects Y5", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, State0} = gpio_exp_hc138:init(env(Handle)),
            {ok, State1} = gpio_exp_hc138:drive([5], 0, State0),
            %% 74HC138 truth table: C B A = 101 selects Y5, A the LSB.
            ?assertEqual(
                [
                    [Handle, 1, 0],
                    [Handle, 2, 0],
                    [Handle, 3, 0],
                    [Handle, 1, 1],
                    [Handle, 2, 0],
                    [Handle, 3, 1]
                ],
                gpio:calls(set_level)
            ),
            ?assertEqual(
                {ok, [1, 1, 1, 1, 1, 0, 1, 1]},
                gpio_exp_hc138:levels(State1)
            ),
            %% Channel 1 puts a high and b and c low; the last group is ours.
            {ok, State2} = gpio_exp_hc138:drive([1], 0, State1),
            ?assertEqual(
                [[Handle, 1, 1], [Handle, 2, 0], [Handle, 3, 0]],
                lists:nthtail(6, gpio:calls(set_level))
            ),
            ?assertEqual(
                {ok, [1, 0, 1, 1, 1, 1, 1, 1]},
                gpio_exp_hc138:levels(State2)
            )
        end)
    ].

-spec unsupported_drive_test_() -> [tuple()].
unsupported_drive_test_() ->
    [
        fixture("every other drive shape is unsupported and writes no line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, State} = gpio_exp_hc138:init(env(Handle)),
            Calls = gpio:calls(),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:drive([5], 1, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:drive([], 0, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:drive([0, 1], 1, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:drive([0, 1], 0, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:drive([8], 0, State)),
            ?assertEqual(Calls, gpio:calls())
        end)
    ].

-spec directions_test_() -> [tuple()].
directions_test_() ->
    [
        fixture("directions answers output for every pin and touches no line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, State} = gpio_exp_hc138:init(env(Handle)),
            Calls = gpio:calls(),
            %% Every pin of the decoder is one of the outputs Y0..Y7.
            ?assertEqual(
                {ok, [output, output, output, output, output, output, output, output]},
                gpio_exp_hc138:directions(State)
            ),
            ?assertEqual(Calls, gpio:calls())
        end)
    ].

-spec unsupported_test_() -> [tuple()].
unsupported_test_() ->
    [
        fixture("pulls and polarity are unsupported and write no line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, State} = gpio_exp_hc138:init(env(Handle)),
            Calls = gpio:calls(),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:pulls(State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:polarity(State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:set_pulls([0], up, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:set_polarity([0], inverted, State)),
            ?assertEqual({error, unsupported}, gpio_exp_hc138:set_directions([0], input, State)),
            ?assertEqual(Calls, gpio:calls())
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

%% The address lines of the decoder.
-spec lines() -> map().
lines() ->
    #{a => 1, b => 2, c => 3}.

%% The env a driver is started with, against the handle the test opened.
-spec env(term()) -> gpio_exp_driver:env().
env(Handle) ->
    #{bus => Handle, lines => lines(), pins => 8, initial => 0, chips => 1}.
