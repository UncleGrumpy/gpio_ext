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

-module(hc165_buttons).

-export([start/0]).

-define(NAME, buttons).
-define(INTERVAL_MS, 100).

-doc """
Starts the `gpio_exp` tree over the two 74HC165 chips and prints the sixteen
button levels for ever.

On a start failure the reason is printed and then raised, so the crash report of
the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    io:format("Starting " ++ ?MODULE_STRING ++ "~n"),
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("Buttons close their inputs to GND; released inputs read high.~n"),
            loop();
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the two chained 74HC165 chips, on this example's three GPIO
lines.
""".
-spec config() -> map().
config() ->
    #{
        gpio => #{},
        expanders => [
            #{
                ic => hc165,
                name => ?NAME,
                chips => 2,
                lines => #{data => 27, clk => 26, load => 14}
            }
        ]
    }.

-doc """
Reads the sixteen inputs with `read/1`, prints the level list and sleeps before
the next read.
""".
-spec loop() -> no_return().
loop() ->
    case gpio_exp:read(?NAME) of
        {ok, Levels} ->
            io:format("buttons: ~p~n", [Levels]);
        {error, Reason} ->
            io:format("read failed: ~p~n", [Reason])
    end,
    timer:sleep(?INTERVAL_MS),
    loop().
