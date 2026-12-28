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

-module(hc4051_switch).

-export([start/0]).

-define(NAME, mux).
-define(PINS, 8).
-define(INTERVAL_MS, 500).

-doc """
Starts the `gpio_exp` tree over the 74HC4051, prints one full read cycle and then
drives one channel at a time through the common line for ever.

On a start failure the reason is printed and then raised, so the crash report of
the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    io:format("Starting " ++ ?MODULE_STRING ++ "~n"),
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            print_read("read cycle", gpio_exp:read(?NAME)),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the 74HC4051, on this example's five GPIO lines.
""".
-spec config() -> map().
config() ->
    #{
        gpio => #{},
        expanders => [
            #{
                ic => hc4051,
                name => ?NAME,
                lines => #{s0 => 26, s1 => 27, s2 => 14, enable => 12, common => 25}
            }
        ]
    }.

-doc """
Drives one channel through the common line, prints the driven read, releases the
channel, prints a real read cycle and moves on to the next channel after a sleep.
""".
-spec loop(Pin :: non_neg_integer()) -> no_return().
loop(Pin) ->
    case gpio_exp:write(?NAME, Pin, high) of
        ok ->
            io:format("driving channel ~B~n", [Pin]),
            print_read("driven read", gpio_exp:read(?NAME)),
            release(Pin);
        {error, Reason} ->
            io:format("drive of channel ~B failed: ~p~n", [Pin, Reason])
    end,
    timer:sleep(?INTERVAL_MS),
    loop((Pin + 1) rem ?PINS).

-doc """
Ends the drive on `Pin` with `set_direction/3` and prints the real read cycle
when the release succeeded, or the error.
""".
-spec release(Pin :: non_neg_integer()) -> ok.
release(Pin) ->
    case gpio_exp:set_direction(?NAME, Pin, input) of
        ok ->
            io:format("released channel ~B~n", [Pin]),
            print_read("read cycle", gpio_exp:read(?NAME));
        {error, Reason} ->
            io:format("release of channel ~B failed: ~p~n", [Pin, Reason])
    end.

-doc """
Prints a `read/1` answer under its label, or the error.
""".
-spec print_read(Label :: string(), Result :: {ok, [high | low | undefined]} | {error, term()}) ->
    ok.
print_read(Label, {ok, Levels}) ->
    io:format("~s: ~p~n", [Label, Levels]);
print_read(Label, {error, Reason}) ->
    io:format("~s failed: ~p~n", [Label, Reason]).
