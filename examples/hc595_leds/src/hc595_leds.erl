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

-module(hc595_leds).

-export([start/0]).

-define(NAME, lamps).
-define(PINS, 16).
-define(INTERVAL_MS, 100).

-doc """
Starts the `gpio_exp` tree over the two 74HC595 chips, clears the outputs and
walks one lit LED across the sixteen pins for ever.

On a start failure the reason is printed and then raised, so the crash report of
the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    io:format("Starting " ++ ?MODULE_STRING ++ "~n"),
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            case gpio_exp:write(?NAME, pattern(none)) of
                ok ->
                    io:format("register cleared~n");
                {error, Reason} ->
                    io:format("clear failed: ~p~n", [Reason])
            end,
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the two chained 74HC595 chips, on this example's four GPIO
lines.
""".
-spec config() -> map().
config() ->
    #{
        gpio => #{},
        expanders => [
            #{
                ic => hc595,
                name => ?NAME,
                chips => 2,
                lines => #{ser => 13, srclk => 12, rclk => 14, srclr => 11}
            }
        ]
    }.

-doc """
Drives the whole sixteen-pin list with one LED lit at `Pin`, prints it and moves
on to the next pin after a short sleep.
""".
-spec loop(Pin :: non_neg_integer()) -> no_return().
loop(Pin) ->
    Levels = pattern(Pin),
    case gpio_exp:write(?NAME, Levels) of
        ok ->
            io:format("pin ~B lit: ~p~n", [Pin, Levels]);
        {error, Reason} ->
            io:format("pin ~B write failed: ~p~n", [Pin, Reason])
    end,
    timer:sleep(?INTERVAL_MS),
    loop((Pin + 1) rem ?PINS).

-doc """
The sixteen levels with `Pin` high and every other pin low, or all low for
`none`.
""".
-spec pattern(Pin :: non_neg_integer() | none) -> [high | low].
pattern(none) ->
    lists:duplicate(?PINS, low);
pattern(Pin) ->
    [
        case I of
            Pin -> high;
            _ -> low
        end
     || I <- lists:seq(0, ?PINS - 1)
    ].
