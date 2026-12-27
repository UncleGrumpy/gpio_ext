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

-module(gpio_exp_pca9554).

-moduledoc """
The driver of the 8-bit PCA953x expanders: the NXP PCA9554 and PCA9554A, the TI
TCA9554, TCA9554A and TCA6408, the PCA9538 among their kin.

The family shares one four-register set over addresses `16#20` to `16#27` (PCA9554,
TCA9554, TCA6408) and `16#38` to `16#3F` (the A variants), one byte per register:

| Register | Meaning | Power-on |
|---|---|---|
| `16#00` | input port, the actual pin levels | - |
| `16#01` | output port, the latch | `16#FF` |
| `16#02` | polarity inversion, 1 = inverted | `16#00` |
| `16#03` | configuration, 1 = input, 0 = output | `16#FF` |

Every pin powers up as an input with its latch high; the family has no pull
resistors, so `pulls/1` and `set_pulls/3` answer `{error, unsupported}`.

Driving a pin is a read-modify-write of the latch (the latch is readable, so other
pins keep their levels across warm reboots and shared chips) followed by the
configuration bit cleared - latch first, then direction, so the pin never glitches. A
pin made an output drives the level its output latch already holds, the power-on latch
until `drive/3` writes it; an input floats.

`init/1` reads the input port once to check the device answers, and writes nothing.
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

%% The registers of the IC, one byte each.
-define(REG_INPUT, 16#00).
-define(REG_LATCH, 16#01).
-define(REG_POLARITY, 16#02).
-define(REG_CONFIG, 16#03).

-doc """
The IC reads its output latch back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of the input port, and remembers the pin
count. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_INPUT) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin from the input port.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_INPUT) of
        {ok, Byte} -> {ok, [bit_of(Bit, Byte) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error -> Error
    end.

-doc """
Reads the level every pin is driven to from the latch, gated by the configuration: an
input pin has no driven level and answers `unknown`.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_two(Bus, Address, ?REG_LATCH, ?REG_CONFIG) of
        {ok, Out, Dir} ->
            {ok, [driven_of(Bit, Out, Dir) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the configuration register.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_CONFIG) of
        {ok, Dir} -> {ok, [dir_of(Bit, Dir) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the family has no pull resistors.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Reads the polarity inversion of every pin from the polarity register.
""".
-spec polarity(map()) -> {ok, [normal | inverted]} | {error, term()}.
polarity(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_POLARITY) of
        {ok, Byte} -> {ok, [pol_of(Bit, Byte) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error -> Error
    end.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output: the latch is
read, changed in the requested pins' bits and written back, and then the
configuration bits are cleared the same way - latch first, then direction.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address} = State) ->
    case rmw(Bus, Address, ?REG_LATCH, Pins, Level) of
        ok ->
            case rmw(Bus, Address, ?REG_CONFIG, Pins, 0) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output, by a read-modify-write of the
configuration register. A pin made an output drives the level its output latch already
holds, the power-on latch until `drive/3` writes it; an input floats.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address} = State) ->
    Value =
        case Direction of
            input -> 1;
            output -> 0
        end,
    case rmw(Bus, Address, ?REG_CONFIG, Pins, Value) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the family has no pull resistors.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Makes every pin of `Pins` invert, or stop inverting, the levels it reads, by a
read-modify-write of the polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {ok, map()} | {error, term()}.
set_polarity(Pins, P, #{bus := Bus, address := Address} = State) ->
    Value =
        case P of
            normal -> 0;
            inverted -> 1
        end,
    case rmw(Bus, Address, ?REG_POLARITY, Pins, Value) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Reads two one-byte registers, the first's answer first.
-spec read_two(gpio_exp_i2c:bus(), byte(), byte(), byte()) ->
    {ok, byte(), byte()} | {error, term()}.
read_two(Bus, Address, Register0, Register1) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register0) of
        {ok, First} ->
            case gpio_exp_i2c:read_reg(Bus, Address, Register1) of
                {ok, Second} -> {ok, First, Second};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
%% Read-modify-writes one register: read, change the pins' bits, write.
-spec rmw(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()], 0 | 1) ->
    ok | {error, term()}.
rmw(Bus, Address, Register, Pins, Value) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Old} ->
            gpio_exp_i2c:write_reg(
                Bus, Address, Register, gpio_exp_driver:fold_pins(Pins, Value, Old)
            );
        {error, _} = Error ->
            Error
    end.

%% @private
-spec bit_of(non_neg_integer(), byte()) -> 0 | 1.
bit_of(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.

%% @private
%% The driven level of one pin: the latch bit when its configuration bit says
%% output, else unknown.
-spec driven_of(non_neg_integer(), byte(), byte()) -> 0 | 1 | unknown.
driven_of(Bit, Out, Dir) ->
    case (Dir band (1 bsl Bit)) =:= 0 of
        true -> bit_of(Bit, Out);
        false -> unknown
    end.

%% @private
-spec dir_of(non_neg_integer(), byte()) -> input | output.
dir_of(Bit, Dir) ->
    case (Dir band (1 bsl Bit)) =:= 0 of
        true -> output;
        false -> input
    end.

%% @private
-spec pol_of(non_neg_integer(), byte()) -> normal | inverted.
pol_of(Bit, Byte) ->
    case bit_of(Bit, Byte) of
        0 -> normal;
        1 -> inverted
    end.
