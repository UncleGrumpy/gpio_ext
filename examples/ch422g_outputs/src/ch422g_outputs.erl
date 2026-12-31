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

-module(ch422g_outputs).

-export([start/0]).

-doc """
Starts the library with the CH422G, drives the initial pattern on pins 0 to 7 and
pins 8 to 11, prints the unsupported input-direction answer on pin 9 and the report,
and enters the driving-and-reading loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("CH422G at 16#24 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("pins 0 to 7 bidirectional, pins 8 to 11 outputs only~n", []),
            ok = gpio_exp:write(
                ?MODULE,
                [high, low, high, low, high, low, high, low, low, low, low, low]
            ),
            ok = gpio_exp:write(?MODULE, 8, low),
            ok = gpio_exp:write(?MODULE, 9, high),
            ok = gpio_exp:write(?MODULE, 10, low),
            ok = gpio_exp:write(?MODULE, 11, high),
            io:format(
                "set_direction pin 9 input: ~p~n",
                [gpio_exp:set_direction(?MODULE, 9, input)]
            ),
            io:format("report: ~p~n", [gpio_exp:report(?MODULE)]),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one CH422G at its fixed address `16#24` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => ch422g, name => ?MODULE, address => 16#24}
        ]
    }.

-doc """
Makes pins 0 to 7 outputs, drives the count on them and the fixed pattern on pins 8 to
11, reads the driven levels back, makes pins 0 to 7 inputs one pin at a time, reads
their actual levels, prints both, sleeps 500 ms, and advances the count.

`Count` cycles through 0 to 255; its low eight bits are pins 0 to 7.
""".
-spec loop(non_neg_integer()) -> no_return().
loop(Count) ->
    lists:foreach(
        fun(Pin) -> ok = gpio_exp:set_direction(?MODULE, Pin, output) end,
        lists:seq(0, 7)
    ),
    Levels =
        [
            case (Count band (1 bsl Bit)) of
                0 -> low;
                _ -> high
            end
         || Bit <- lists:seq(0, 7)
        ] ++ [low, high, low, high],
    ok = gpio_exp:write(?MODULE, Levels),
    io:format("count ~p driven: ~p~n", [Count, gpio_exp:read(?MODULE)]),
    lists:foreach(
        fun(Pin) -> ok = gpio_exp:set_direction(?MODULE, Pin, input) end,
        lists:seq(0, 7)
    ),
    io:format("count ~p input: ~p~n", [Count, gpio_exp:read(?MODULE)]),
    timer:sleep(500),
    loop((Count + 1) rem 256).
