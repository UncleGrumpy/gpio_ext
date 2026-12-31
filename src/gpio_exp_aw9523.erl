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

-module(gpio_exp_aw9523).

-moduledoc """
The driver of the Awinic AW9523B, a 16-pin expander with LED-driver roots, the one on
the M5Stack CoreS3 (address `16#58`; the AD0 and AD1 pins pick `16#58` to `16#5B`).

The register file is pointer-addressed, one byte per port, port 0 for pins 0 to 7 and
port 1 for pins 8 to 15, the pointer auto-incrementing across a port pair:

| Register | Meaning | Power-on |
|---|---|---|
| `16#00`, `16#01` | input levels, port 0 / 1 (reading them clears INTN) | - |
| `16#02`, `16#03` | output levels, port 0 / 1 | levels set by the AD0/AD1 strapping |
| `16#04`, `16#05` | configuration, 0 = output, 1 = input | `16#00`, all outputs |
| `16#10` | chip ID, reads `16#23` | `16#23` |
| `16#11` | GCR, bit 4 = port 0 push-pull | `16#00`, port 0 open-drain |

Everything this driver touches is readable back, so the device state machine starts
`tracked`. The pins power up as GPIO outputs - not inputs - whose levels the AD0/AD1
strapping picks, and port 0 powers up open-drain: a driven-high pin of port 0 needs an
external pull-up until other firmware sets GCR bit 4. This driver writes nothing at
start: `init/1` reads the ID register once to check the device answers (and to assert
it is the chip the IC is named for), so starting the library never glitches a pin, and
the LED-mode and dimming registers are never touched - a pin other firmware left in
LED mode does not act as a GPIO, and changing that is not part of this version.

Driving a pin is a read-modify-write of the output register followed by the
configuration bit cleared - level first, then direction, so the pin never glitches -
and only the requested pins' bits change, so the other pins keep their levels across
warm reboots and shared chips. There is no pull hardware and no polarity register:
`pulls/1` and `polarity/1` answer `{error, unsupported}`.
""".
-behaviour(gpio_exp_driver).

-export([
    directions/1,
    driven/1,
    drive/3,
    init/1,
    levels/1,
    polarity/1,
    pulls/1,
    reads_back/0,
    set_directions/3,
    set_polarity/3,
    set_pulls/3
]).

%% The register pairs of the two ports, port 0 first, the pointer
%% auto-incrementing from port 0's address to port 1's in one two-byte transfer.
-define(REG_INPUT, 16#00).
-define(REG_OUTPUT, 16#02).
-define(REG_CONFIG, 16#04).
-define(REG_ID, 16#10).

%% The chip ID the ID register answers with.
-define(CHIP_ID, 16#23).

-doc """
The IC reads its output registers back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here, and is an AW9523B, with one read of the ID register, and
remembers the pin count. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_ID) of
        {ok, ?CHIP_ID} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {ok, Id} -> {error, {bad_chip_id, Id}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin from the input ports; reading them clears the
chip's interrupt line, which this library does not use.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c_util:read_pair(Bus, Address, ?REG_INPUT) of
        {ok, Low, High} ->
            {ok, [gpio_exp_i2c_util:bit_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level every pin is driven to from the output registers, gated by the
configuration: an input pin has no driven level and answers `unknown`.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c_util:read_pair(Bus, Address, ?REG_OUTPUT) of
        {ok, LowOut, HighOut} ->
            case gpio_exp_i2c_util:read_pair(Bus, Address, ?REG_CONFIG) of
                {ok, LowDir, HighDir} ->
                    {ok, [
                        gpio_exp_i2c_util:driven_of(Bit, LowOut, HighOut, LowDir, HighDir)
                     || Bit <- lists:seq(0, Pins - 1)
                    ]};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the configuration registers.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c_util:read_pair(Bus, Address, ?REG_CONFIG) of
        {ok, LowDir, HighDir} ->
            {ok, [gpio_exp_i2c_util:dir_of(Bit, LowDir, HighDir) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers `{error, unsupported}`: the IC has no pull hardware.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the IC has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output: per port, the
output register is read, changed in the requested pins' bits and written back, and
then the configuration bit is cleared the same way - level first, then direction.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address} = State) ->
    case gpio_exp_i2c_util:per_port(Pins, fun rmw_output/3, [Level, Bus, Address]) of
        ok ->
            case gpio_exp_i2c_util:per_port(Pins, fun clear_config/3, [Bus, Address]) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output, per port, by a read-modify-write of
the configuration registers. A pin made an output drives the level its output latch
already holds, the power-on latch until `drive/3` writes it; an input floats.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address} = State) ->
    Value =
        case Direction of
            input -> 1;
            output -> 0
        end,
    case gpio_exp_i2c_util:per_port(Pins, fun rmw_config/3, [Value, Bus, Address]) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the IC has no pull hardware.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the IC has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
-spec rmw_output(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
rmw_output(Port, Pins, [Level, Bus, Address]) ->
    gpio_exp_i2c_util:rmw(Bus, Address, ?REG_OUTPUT + Port, Pins, Level).

%% @private
-spec clear_config(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
clear_config(Port, Pins, [Bus, Address]) ->
    gpio_exp_i2c_util:rmw(Bus, Address, ?REG_CONFIG + Port, Pins, 0).

%% @private
-spec rmw_config(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
rmw_config(Port, Pins, [Value, Bus, Address]) ->
    gpio_exp_i2c_util:rmw(Bus, Address, ?REG_CONFIG + Port, Pins, Value).
