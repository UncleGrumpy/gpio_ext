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

-module(aw9523b_leds).

-export([start/0]).

-doc """
Starts the library with the AW9523B and enters the LED-chasing loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("AW9523B at 16#58 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("eight LEDs on P0 pins 0 to 7 from 3V3 through series resistors~n", []),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one AW9523B at its default address `16#58` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => aw9523b, name => ?MODULE, address => 16#58}
        ]
    }.

-doc """
Lights one LED on pins 0 to 7 through `write/2`, prints the pin, sleeps 100 ms, and
moves to the next pin, wrapping from pin 7 to pin 0.
""".
-spec loop(non_neg_integer()) -> no_return().
loop(Pin) ->
    Levels =
        [
            case P of
                Pin -> low;
                _ -> high
            end
         || P <- lists:seq(0, 7)
        ] ++ lists:duplicate(8, low),
    ok = gpio_exp:write(?MODULE, Levels),
    io:format("LED on pin ~p~n", [Pin]),
    timer:sleep(100),
    loop((Pin + 1) rem 8).
