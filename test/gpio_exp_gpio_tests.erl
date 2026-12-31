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

-module(gpio_exp_gpio_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec open_test_() -> [tuple()].
open_test_() ->
    [
        fixture("open with no parameters answers a handle", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ?assertEqual([Handle], gpio:opened())
        end),
        fixture("open refuses a value that is no map", fun() ->
            Value = not_a_map,
            ?assertEqual({error, {invalid_value, gpio, Value}}, gpio_exp_gpio:open(Value))
        end),
        fixture("open refuses an unknown key", fun() ->
            ?assertEqual(
                {error, {unknown_key, {gpio, any}}},
                gpio_exp_gpio:open(#{any => 1})
            )
        end)
    ].

-spec set_direction_test_() -> [tuple()].
set_direction_test_() ->
    [
        fixture("set_direction records the direction of a line", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_direction(Handle, 7, output),
            ?assertEqual(#{7 => output}, gpio:directions())
        end)
    ].

-spec set_level_test_() -> [tuple()].
set_level_test_() ->
    [
        fixture("set_level stores 0 and 1 which get reads back", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_level(Handle, 4, 0),
            ?assertEqual(low, gpio:get(Handle, 4)),
            ok = gpio_exp_gpio:set_level(Handle, 4, 1),
            ?assertEqual(high, gpio:get(Handle, 4))
        end)
    ].

-spec read_test_() -> [tuple()].
read_test_() ->
    [
        fixture("read answers a put level and low when unconfigured", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:put(Handle, 5, high),
            ?assertEqual({ok, 1}, gpio_exp_gpio:read(Handle, 5)),
            ?assertEqual({ok, 0}, gpio_exp_gpio:read(Handle, 6))
        end)
    ].

-spec closed_test_() -> [tuple()].
closed_test_() ->
    [
        fixture("a closed handle answers noproc under gpio_error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:close(Handle),
            ?assertEqual(
                {error, {gpio_error, noproc}},
                gpio_exp_gpio:set_level(Handle, 1, 1)
            ),
            ?assertEqual({error, {gpio_error, noproc}}, gpio_exp_gpio:read(Handle, 1))
        end)
    ].

-spec error_test_() -> [tuple()].
error_test_() ->
    [
        fixture("an injected error comes back under gpio_error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error({Handle, 3}, {error, nack}),
            ?assertEqual(
                {error, {gpio_error, nack}},
                gpio_exp_gpio:set_level(Handle, 3, 1)
            )
        end),
        fixture("an injected raise becomes gpio_error with gpio_failed", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error({Handle, 2}, {raise, error, badarg}),
            ?assertEqual(
                {error, {gpio_error, {gpio_failed, error, badarg}}},
                gpio_exp_gpio:set_direction(Handle, 2, input)
            )
        end),
        fixture("an injected bare error becomes gpio_error with error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error(Handle, error),
            ?assertEqual({error, {gpio_error, error}}, gpio_exp_gpio:read(Handle, 0))
        end),
        fixture("a foreign read return becomes bad_return under gpio_error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error({Handle, 0}, surprise),
            ?assertEqual(
                {error, {gpio_error, {bad_return, read, surprise}}},
                gpio_exp_gpio:read(Handle, 0)
            )
        end),
        fixture("a close error comes back under gpio_error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error(Handle, {error, busy}),
            ?assertEqual({error, {gpio_error, busy}}, gpio_exp_gpio:close(Handle))
        end)
    ].

-spec calls_test_() -> [tuple()].
calls_test_() ->
    [
        fixture("close is logged", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:close(Handle),
            ?assertEqual([[Handle]], gpio:calls(close))
        end),
        fixture("calls(read) holds the argument list of each read", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            {ok, 0} = gpio_exp_gpio:read(Handle, 5),
            ?assertEqual([[Handle, 5]], gpio:calls(read))
        end)
    ].

-spec line_test_() -> [tuple()].
line_test_() ->
    [
        fixture("a {Bank, Pin} line reaches gpio unchanged", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_direction(Handle, {b, 5}, input),
            ?assertEqual([[Handle, {b, 5}, input]], gpio:calls(set_direction))
        end),
        fixture("an {wl, Pin} line reaches gpio unchanged", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_direction(Handle, {wl, 1}, input),
            ?assertEqual([[Handle, {wl, 1}, input]], gpio:calls(set_direction))
        end),
        fixture("the first bank is accepted", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_direction(Handle, {a, 0}, input)
        end),
        fixture("the last bank is accepted", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio_exp_gpio:set_direction(Handle, {k, 15}, input)
        end),
        fixture("a bank past k is refused without a gpio call", fun() ->
            Line = {l, 3},
            ?assertEqual(
                {error, {invalid_value, line, Line}},
                gpio_exp_gpio:set_direction(undefined, Line, input)
            ),
            ?assertEqual([], gpio:calls())
        end),
        fixture("a compound bank atom is refused without a gpio call", fun() ->
            Line = {ab, 3},
            ?assertEqual(
                {error, {invalid_value, line, Line}},
                gpio_exp_gpio:set_direction(undefined, Line, input)
            ),
            ?assertEqual([], gpio:calls())
        end),
        fixture("a pin past 15 is refused without a gpio call", fun() ->
            Line = {a, 16},
            ?assertEqual(
                {error, {invalid_value, line, Line}},
                gpio_exp_gpio:set_direction(undefined, Line, input)
            ),
            ?assertEqual([], gpio:calls())
        end),
        fixture("an {wl, Pin} line past 2 is refused without a gpio call", fun() ->
            Line = {wl, 3},
            ?assertEqual(
                {error, {invalid_value, line, Line}},
                gpio_exp_gpio:set_direction(undefined, Line, input)
            ),
            ?assertEqual([], gpio:calls())
        end),
        fixture("a negative line is refused without a gpio call", fun() ->
            ?assertEqual(
                {error, {invalid_value, line, -1}},
                gpio_exp_gpio:set_direction(undefined, -1, input)
            ),
            ?assertEqual([], gpio:calls())
        end),
        fixture("a line that is no number or pair is refused without a gpio call", fun() ->
            Line = x,
            ?assertEqual(
                {error, {invalid_value, line, Line}},
                gpio_exp_gpio:set_direction(undefined, Line, input)
            ),
            ?assertEqual([], gpio:calls())
        end)
    ].

-spec validation_test_() -> [tuple()].
validation_test_() ->
    [
        fixture("set_direction refuses output_od without a gpio call", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ?assertEqual(
                {error, {invalid_value, direction, output_od}},
                gpio_exp_gpio:set_direction(Handle, 0, output_od)
            ),
            ?assertEqual([], gpio:calls(set_direction))
        end),
        fixture("set_level refuses the level 2 without a gpio call", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ?assertEqual(
                {error, {invalid_value, level, 2}},
                gpio_exp_gpio:set_level(Handle, 0, 2)
            ),
            ?assertEqual([], gpio:calls(set_level))
        end)
    ].

-spec handle_error_test_() -> [tuple()].
handle_error_test_() ->
    [
        fixture("an error injected for a whole handle comes back under gpio_error", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_error(Handle, {error, busy}),
            ?assertEqual(
                {error, {gpio_error, busy}},
                gpio_exp_gpio:set_direction(Handle, 1, input)
            )
        end)
    ].

-spec stop_test_() -> [tuple()].
stop_test_() ->
    [
        fixture("stop closes every handle", fun() ->
            {ok, Handle} = gpio_exp_gpio:open(#{}),
            ok = gpio:stop(),
            ?assertEqual([], gpio:opened()),
            ?assertEqual({error, {gpio_error, noproc}}, gpio_exp_gpio:read(Handle, 0))
        end)
    ].

-spec open_result_test_() -> [tuple()].
open_result_test_() ->
    [
        fixture(
            "set_open_result with an error tuple makes open answer it under gpio_error", fun() ->
                ok = gpio:set_open_result({error, busy}),
                ?assertEqual({error, {gpio_error, busy}}, gpio_exp_gpio:open(#{}))
            end
        ),
        fixture(
            "set_open_result with a raise makes open answer gpio_error with gpio_failed", fun() ->
                ok = gpio:set_open_result({raise, error, undef}),
                ?assertEqual(
                    {error, {gpio_error, {gpio_failed, error, undef}}},
                    gpio_exp_gpio:open(#{})
                )
            end
        ),
        fixture(
            "set_open_result with a bare error makes open answer gpio_error with error", fun() ->
                ok = gpio:set_open_result(error),
                ?assertEqual({error, {gpio_error, error}}, gpio_exp_gpio:open(#{}))
            end
        ),
        fixture("set_open_result(undefined) restores a handle", fun() ->
            ok = gpio:set_open_result({error, busy}),
            {error, {gpio_error, busy}} = gpio_exp_gpio:open(#{}),
            ok = gpio:set_open_result(undefined),
            ?assertMatch({ok, _}, gpio_exp_gpio:open(#{}))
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
