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

-module(pi4io_tab5).

-export([start/0]).

-doc """
Starts the library with the Tab 5 board map and its two PI4IOE5V6408 expanders, prints
the report of each and a pin function of each, and enters the headphone-detect loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format(
                "M5Stack Tab 5: two PI4IOE5V6408 at 16#43 and 16#44 on SCL GPIO 32, SDA GPIO 31~n",
                []
            ),
            io:format("tab5_io report: ~p~n", [gpio_exp:report(tab5_io)]),
            io:format("tab5_power report: ~p~n", [gpio_exp:report(tab5_power)]),
            io:format(
                "tab5_io pin 0 function: ~p~n",
                [gpio_exp:function(tab5_io, 0)]
            ),
            io:format(
                "tab5_power pin 7 function: ~p~n",
                [gpio_exp:function(tab5_power, 7)]
            ),
            loop(tab5_io);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: the Tab 5 board map and its two PI4IOE5V6408
expanders on the system I2C bus, at `16#43` and `16#44`.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 32, sda => 31, clock_speed_hz => 100000},
        board => tab5,
        expanders => [
            #{ic => pi4ioe5v6408, name => tab5_io, address => 16#43},
            #{ic => pi4ioe5v6408, name => tab5_power, address => 16#44}
        ]
    }.

-doc """
Reads `headphone_detect`, pin 7 of the `16#43` expander, prints its level, sleeps
1000 ms, and repeats.
""".
-spec loop(atom()) -> no_return().
loop(Name) ->
    io:format("headphone_detect: ~p~n", [gpio_exp:read(Name, 7)]),
    timer:sleep(1000),
    loop(Name).
