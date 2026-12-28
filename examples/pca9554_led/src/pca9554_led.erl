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

-module(pca9554_led).

-export([start/0]).

-doc """
Starts the library with the PCA9554A, blinks the LED once, prints the directions of
the LED and button pins, and enters the button-reading loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("PCA9554A at 16#38 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("LED on pin 0 through a series resistor to GND~n", []),
            io:format("button on pin 1 to GND with an external pull-up to 3V3~n", []),
            ok = gpio_exp:write(?MODULE, 0, low),
            timer:sleep(300),
            ok = gpio_exp:write(?MODULE, 0, high),
            %% The button's pin is an input whatever the last firmware left it as.
            ok = gpio_exp:set_direction(?MODULE, 1, input),
            io:format("direction pin 0: ~p~n", [gpio_exp:get_direction(?MODULE, 0)]),
            io:format("direction pin 1: ~p~n", [gpio_exp:get_direction(?MODULE, 1)]),
            loop(?MODULE);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one PCA9554A at its default address `16#38` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => pca9554a, name => ?MODULE, address => 16#38}
        ]
    }.

-doc """
Reads the button every 200 ms and prints one line with the answer of `read/2`.
""".
-spec loop(atom()) -> no_return().
loop(Name) ->
    io:format("button: ~p~n", [gpio_exp:read(Name, 1)]),
    timer:sleep(200),
    loop(Name).
