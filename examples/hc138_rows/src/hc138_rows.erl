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

-module(hc138_rows).

-export([start/0]).

-define(NAME, decoder).
-define(PINS, 8).
-define(INTERVAL_MS, 500).

-doc """
Starts the `gpio_exp` tree over the 74HC138, prints its start state and walks the
one low output through the eight pins for ever.

On a start failure the reason is printed and then raised, so the crash report of
the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    io:format("Starting " ++ ?MODULE_STRING ++ "~n"),
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            print_read("start state", gpio_exp:read(?NAME)),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the 74HC138, on this example's three GPIO lines.
""".
-spec config() -> map().
config() ->
    #{
        gpio => #{},
        expanders => [
            #{
                ic => hc138,
                name => ?NAME,
                lines => #{a => 16, b => 17, c => 18}
            }
        ]
    }.

-doc """
Writes pin `Pin` low with `write/3`, prints the pin and the decoder outputs and
moves on to the next pin after a sleep.
""".
-spec loop(Pin :: non_neg_integer()) -> no_return().
loop(Pin) ->
    case gpio_exp:write(?NAME, Pin, low) of
        ok ->
            io:format("pin ~B low~n", [Pin]),
            print_read("outputs", gpio_exp:read(?NAME));
        {error, Reason} ->
            io:format("select of pin ~B failed: ~p~n", [Pin, Reason])
    end,
    timer:sleep(?INTERVAL_MS),
    loop((Pin + 1) rem ?PINS).

-doc """
Prints a `read/1` answer under its label, or the error.
""".
-spec print_read(Label :: string(), Result :: {ok, [high | low]} | {error, term()}) -> ok.
print_read(Label, {ok, Levels}) ->
    io:format("~s: ~p~n", [Label, Levels]);
print_read(Label, {error, Reason}) ->
    io:format("~s failed: ~p~n", [Label, Reason]).
