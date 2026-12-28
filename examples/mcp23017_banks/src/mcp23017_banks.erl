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

-module(mcp23017_banks).

-export([start/0]).

-doc """
Starts the library with the MCP23017, sets up bank B's inputs, pull-ups and inverted
polarity on pin 8, prints them once, and enters the counting loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("MCP23017 at 16#20 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("bank A (pins 0..7) outputs with counting pattern~n", []),
            io:format("bank B (pins 8..15) inputs with pull-ups, pin 8 active low~n", []),
            lists:foreach(
                fun(Pin) -> ok = gpio_exp:set_direction(?MODULE, Pin, input) end,
                lists:seq(8, 15)
            ),
            lists:foreach(
                fun(Pin) -> ok = gpio_exp:set_pin_pull(?MODULE, Pin, up) end,
                lists:seq(8, 15)
            ),
            io:format(
                "bank B pulls: ~p~n",
                [[gpio_exp:get_pull(?MODULE, Pin) || Pin <- lists:seq(8, 15)]]
            ),
            ok = gpio_exp:set_active(?MODULE, 8, low),
            io:format("pin 8 active level: ~p~n", [gpio_exp:get_active(?MODULE, 8)]),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one MCP23017 at its default address `16#20` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => mcp23017, name => ?MODULE, address => 16#20}
        ]
    }.

-doc """
Drives the count on bank A through `write/2`, puts bank B back to inputs, prints the
count and the bank B readings, sleeps 500 ms, and advances the count.

`Count` cycles through 0 to 255; its low eight bits are pins 0 to 7.
""".
-spec loop(non_neg_integer()) -> no_return().
loop(Count) ->
    Levels =
        [
            case (Count band (1 bsl Bit)) of
                0 -> low;
                _ -> high
            end
         || Bit <- lists:seq(0, 7)
        ] ++ lists:duplicate(8, low),
    ok = gpio_exp:write(?MODULE, Levels),
    Directions = lists:duplicate(8, output) ++ lists:duplicate(8, input),
    ok = gpio_exp:set_direction(?MODULE, Directions),
    BankB = [gpio_exp:read(?MODULE, Pin) || Pin <- lists:seq(8, 15)],
    io:format("count ~p, bank B: ~p~n", [Count, BankB]),
    timer:sleep(500),
    loop((Count + 1) rem 256).
