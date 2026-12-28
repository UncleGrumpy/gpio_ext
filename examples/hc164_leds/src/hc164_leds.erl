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

-module(hc164_leds).

-export([start/0]).

-define(NAME, leds).
-define(PINS, 8).
-define(INTERVAL_MS, 150).

-doc """
Starts the `gpio_exp` tree over the 74HC164, writes the first lit LED at pin 0
and shifts it around the eight pins for ever.

On a start failure the reason is printed and then raised, so the crash report of
the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    io:format("Starting " ++ ?MODULE_STRING ++ "~n"),
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            write_pattern(0, gpio_exp:write(?NAME, pattern(0))),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the 74HC164, on this example's two GPIO lines.
""".
-spec config() -> map().
config() ->
    #{
        gpio => #{},
        expanders => [
            #{
                ic => hc164,
                name => ?NAME,
                lines => #{data => 25, clk => 26}
            }
        ]
    }.

-doc """
Drives the lit pin low and the next pin high with `write/3`, prints the pattern
and moves on after a short sleep.
""".
-spec loop(Pin :: non_neg_integer()) -> no_return().
loop(Pin) ->
    Next = (Pin + 1) rem ?PINS,
    case gpio_exp:write(?NAME, Pin, low) of
        ok ->
            case gpio_exp:write(?NAME, Next, high) of
                ok ->
                    io:format("pin ~B lit: ~p~n", [Next, pattern(Next)]);
                {error, Reason} ->
                    io:format("pin ~B high failed: ~p~n", [Next, Reason])
            end;
        {error, Reason} ->
            io:format("pin ~B low failed: ~p~n", [Pin, Reason])
    end,
    timer:sleep(?INTERVAL_MS),
    loop(Next).

-doc """
Prints the start pattern at pin 0 when its write succeeded, or the error.
""".
-spec write_pattern(Pin :: non_neg_integer(), Result :: ok | {error, term()}) -> ok.
write_pattern(Pin, ok) ->
    io:format("pin ~B lit: ~p~n", [Pin, pattern(Pin)]);
write_pattern(Pin, {error, Reason}) ->
    io:format("start pattern for pin ~B failed: ~p~n", [Pin, Reason]).

-doc """
The eight levels with `Pin` high and every other pin low.
""".
-spec pattern(Pin :: non_neg_integer()) -> [high | low].
pattern(Pin) ->
    [
        case I of
            Pin -> high;
            _ -> low
        end
     || I <- lists:seq(0, ?PINS - 1)
    ].
