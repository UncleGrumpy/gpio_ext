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

-module(pca9555_walk).

-export([start/0]).

-doc """
Starts the library with the PCA9555 and enters the walking LED loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format("PCA9555 at 16#20 on SDA GPIO 21, SCL GPIO 22~n", []),
            io:format("sixteen LEDs on pins 0 to 15 through series resistors to GND~n", []),
            loop(0);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: one PCA9555 at its default address `16#20` on the
example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        expanders => [
            #{ic => pca9555, name => ?MODULE, address => 16#20}
        ]
    }.

-doc """
Drives the whole sixteen-pin list with one pin high, prints the pin and the levels
read back, sleeps 100 ms, and advances the lit pin from 0 to 15 and back.

`Step` counts 0 to 30: pins 0 to 15 on the way up and pins 15 to 0 on the way back.
""".
-spec loop(non_neg_integer()) -> no_return().
loop(Step) ->
    Pin =
        case Step =< 15 of
            true -> Step;
            false -> 30 - Step
        end,
    Levels = [
        case P of
            Pin -> high;
            _ -> low
        end
     || P <- lists:seq(0, 15)
    ],
    ok = gpio_exp:write(?MODULE, Levels),
    io:format("pin ~p high, levels: ~p~n", [Pin, gpio_exp:read(?MODULE)]),
    timer:sleep(100),
    loop((Step + 1) rem 31).
