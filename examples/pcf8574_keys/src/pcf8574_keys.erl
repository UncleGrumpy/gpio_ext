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

-module(pcf8574_keys).

-export([start/0]).

-doc """
Starts the library with the PCF8574, sets the button pins high and the LED pin low,
and enters the button-scanning loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("PCF8574 at 16#20 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("buttons on pins 0 to 6 to GND, LED on pin 7 active low~n", []),
            ok = gpio_exp:write(
                ?MODULE,
                [high, high, high, high, high, high, high, low]
            ),
            loop(?MODULE);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one PCF8574 at its default address `16#20` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => pcf8574, name => ?MODULE, address => 16#20}
        ]
    }.

-doc """
Reads all eight pins every 100 ms and prints the button pins, 0 to 6, that read low.

`read/1` answers the actual levels; pin 7 is the LED's low drive and is not scanned.
""".
-spec loop(atom()) -> no_return().
loop(Name) ->
    case gpio_exp:read(Name) of
        {ok, Levels} ->
            Pressed = [
                Pin
             || Pin <- lists:seq(0, 6), lists:nth(Pin + 1, Levels) =:= low
            ],
            io:format("pressed pins: ~p~n", [Pressed]);
        {error, Reason} ->
            io:format("read failed: ~p~n", [Reason])
    end,
    timer:sleep(100),
    loop(Name).
