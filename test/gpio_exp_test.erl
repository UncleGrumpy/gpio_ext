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

%% Helpers shared by the eunit suite of gpio_exp.

-module(gpio_exp_test).

-export([with_doubles/1, setup/0, cleanup/1, beam_path/1]).
-export_type([variant/0]).

-type variant() :: port | nif.

%% Runs each test of `Tests` with its own fresh `i2c` double, torn down afterwards
%% whether the test passes or fails.
%%
%% A test is `{"name", fun() -> ... end}`, and runs once. One written as
%% `fun({Variant, Params}) -> ... end}` runs twice instead: as `"port driver: name"`
%% with `Params`, and as `"NIF: name"` with the same and `use_nif => true`. `Params`
%% holds the three values the ESP32 driver requires, so a test opens the bus with
%% `gpio_exp_i2c:open(Params)`, or with a map built from it. One written as
%% `{timeout, Seconds, fun(({Variant, Params}) -> ... end}` runs twice with that many
%% seconds for each, instead of the five eunit gives: for a test that waits on
%% timers, which a load on the machine stretches.
-spec with_doubles([
    {string(), fun(() -> any()) | fun(({variant(), map()}) -> any()) | timed_test()}
]) -> [tuple()].
with_doubles(Tests) ->
    lists:append([cases(Name, Fun) || {Name, Fun} <- Tests]).

-spec cases(string(), fun(() -> any()) | fun(({variant(), map()}) -> any()) | timed_test()) ->
    [tuple()].
cases(Name, {timeout, Seconds, Fun}) when is_function(Fun, 1) ->
    [
        fixture("port driver: " ++ Name, fun() -> Fun({port, params()}) end, Seconds),
        fixture("NIF: " ++ Name, fun() -> Fun({nif, (params())#{use_nif => true}}) end, Seconds)
    ];
cases(Name, Fun) when is_function(Fun, 0) ->
    [fixture(Name, fun() -> Fun() end)];
cases(Name, Fun) when is_function(Fun, 1) ->
    [
        fixture("port driver: " ++ Name, fun() -> Fun({port, params()}) end),
        fixture("NIF: " ++ Name, fun() -> Fun({nif, (params())#{use_nif => true}}) end)
    ].

%% The parameters of a bus on the ESP32, for the port driver.
-spec params() -> map().
params() ->
    #{sda => 21, scl => 22, clock_speed_hz => 100000}.

-spec fixture(string(), fun(() -> any())) -> tuple().
fixture(Name, Fun) ->
    {setup, fun setup/0, fun cleanup/1, fun(_State) -> {Name, Fun} end}.

%% The same, with as many seconds for the test as given.
-spec fixture(string(), fun(() -> any()), pos_integer()) -> tuple().
fixture(Name, Fun, Seconds) ->
    {setup, fun setup/0, fun cleanup/1, fun(_State) -> {timeout, Seconds, {Name, Fun}} end}.

%% A test of the two variants with its own limit in seconds.
-type timed_test() :: {timeout, pos_integer(), fun(({variant(), map()}) -> any())}.

-spec setup() -> ok.
setup() ->
    i2c:reset().

%% The beam file of a module of the library. Under the coverage profile the module
%% is loaded from cover, and `code:which/1` answers `cover_compiled` instead of a path.
-spec beam_path(module()) -> file:filename().
beam_path(Module) ->
    case code:which(Module) of
        cover_compiled ->
            filename:join([code:lib_dir(gpio_exp), "ebin", atom_to_list(Module) ++ ".beam"]);
        Path ->
            Path
    end.

-spec cleanup(term()) -> ok.
cleanup(_State) ->
    case ets:info(gpio_exp_i2c_double) of
        undefined -> ok;
        _ -> ets:delete(gpio_exp_i2c_double)
    end,
    ok.
