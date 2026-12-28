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

-module(ch32v003_cam).

-export([start/0]).

-doc """
Starts the library with the Waveshare ESP32-S3-CAM board map and its CH32V003,
writes `audio_power` and `amp_enable` high, prints the report, and enters the
reporting loop.

On a start failure the reason is printed with `io:format` and then raised, so the
crash report of the virtual machine names it.
""".
-spec start() -> no_return().
start() ->
    case gpio_exp:start_link(config()) of
        {ok, _Supervisor} ->
            io:format(
                "Waveshare ESP32-S3-CAM: CH32V003 at 16#24 on SDA GPIO 21, SCL GPIO 22~n", []
            ),
            io:format("pin 6 audio_power on, pin 4 amp_enable on~n", []),
            ok = gpio_exp:write(cam_ctl, 6, high),
            ok = gpio_exp:write(cam_ctl, 4, high),
            loop(cam_ctl);
        {error, Reason} ->
            io:format("gpio_exp failed to start: ~p~n", [Reason]),
            erlang:error(Reason)
    end.

-doc """
The configuration of the example: the Waveshare ESP32-S3-CAM board map and its
CH32V003 at the fixed address `16#24` on the example's I2C bus.
""".
-spec config() -> map().
config() ->
    #{
        i2c => #{scl => 22, sda => 21, clock_speed_hz => 100000},
        board => waveshare_s3_cam,
        expanders => [
            #{ic => ch32v003, name => cam_ctl, address => 16#24}
        ]
    }.

-doc """
Prints the report of every pin, sleeps 10 s, and repeats.

The chip cannot be read back, so the states are the shadow's and the functions are
`undefined` where the board map names none.
""".
-spec loop(atom()) -> no_return().
loop(Name) ->
    io:format("report: ~p~n", [gpio_exp:report(Name)]),
    timer:sleep(10000),
    loop(Name).
