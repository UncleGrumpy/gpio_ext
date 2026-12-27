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

-module(gpio_exp_mcp230xx).

-moduledoc """
The driver of the Microchip MCP23008 (8 pins) and MCP23017 and MCP23018 (16 pins).

The register file is pointer-addressed, one byte per port, at addresses `16#20` to
`16#27` (the A0 to A2 pins). On the 16-pin parts the register pairs sit interleaved,
the A port at the even address and the B port at the odd one, and the pointer
auto-increments across a pair, so one two-byte read or write per register pair serves
both ports, A first:

| Pair | A | B | MCP23008 | Power-on |
|---|---|---|---|---|
| IODIR | `16#00` | `16#01` | `16#00` | `16#FF`, inputs |
| IPOL | `16#02` | `16#03` | `16#01` | `16#00` |
| GPPU | `16#0C` | `16#0D` | `16#06` | `16#00` |
| GPIO | `16#12` | `16#13` | `16#09` | reads the pins |
| OLAT | `16#14` | `16#15` | `16#0A` | `16#00` |

The 8-bit part has one port and single-byte registers at its own addresses. Everything
this driver touches is readable back, so the device state machine starts `tracked`.

The parts power up with all pins inputs and no pull-ups, which this driver leaves as
they are: `init/1` reads the output latch once to check the device answers and writes
nothing, so starting the library never glitches a pin other firmware left driven.
Pulls are the 100 kOhm pull-ups of GPPU, up only: `set_pulls/3` with `down` answers
`{error, unsupported}`. There is no pull-down hardware anywhere in the family.

Driving a pin is a read-modify-write of the latch followed by the IODIR bit cleared -
latch first, then direction, so the pin never glitches - and only the requested pins'
bits change, so the other pins keep their levels across warm reboots and shared chips.
A pin made an output drives the level its output latch already holds, the power-on
latch until `drive/3` writes it; an input floats.

Quirks the module doc of `m:gpio_exp` carries and the board has to live with:
the MCP23018's outputs are open-drain, so a driven high needs an external pull-up; on
a REV D MCP23017 the GPA7 and GPB7 pins read unreliable as inputs. The interrupt
registers, the IOCON and the MCP23008's Bank bit are never touched.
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

%% The register pairs of the 16-pin parts: A port first, the pointer
%% auto-incrementing from the A address to the B address in one two-byte transfer.
-define(REG_IODIR_A, 16#00).
-define(REG_IPOL_A, 16#02).
-define(REG_GPPU_A, 16#0C).
-define(REG_GPIO_A, 16#12).
-define(REG_OLAT_A, 16#14).

%% The single registers of the MCP23008.
-define(REG08_IODIR, 16#00).
-define(REG08_IPOL, 16#01).
-define(REG08_GPPU, 16#06).
-define(REG08_GPIO, 16#09).
-define(REG08_OLAT, 16#0A).

-doc """
The IC reads its output latch back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of the output latch, and remembers the pin
count and the register set. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := 8}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG08_OLAT) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => 8}};
        {error, _} = Error -> Error
    end;
init(#{bus := Bus, address := Address, pins := 16}) ->
    case gpio_exp_i2c:read_regs(Bus, Address, ?REG_OLAT_A, 2) of
        {ok, <<_Low, _High>>} -> {ok, #{bus => Bus, address => Address, pins => 16}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin from the GPIO registers.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_gpio(Bus, Address, Pins) of
        {ok, Low, High} ->
            {ok, [bit_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level every pin is driven to from the latches, gated by the directions: an
input pin has no driven level and answers `unknown`.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_olat(Bus, Address, Pins) of
        {ok, LowOut, HighOut} ->
            case read_iodir(Bus, Address, Pins) of
                {ok, LowDir, HighDir} ->
                    {ok, [
                        driven_of(Bit, LowOut, HighOut, LowDir, HighDir)
                     || Bit <- lists:seq(0, Pins - 1)
                    ]};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the IODIR registers.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_iodir(Bus, Address, Pins) of
        {ok, LowDir, HighDir} ->
            {ok, [dir_of(Bit, LowDir, HighDir) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the pull of every pin from the GPPU registers: an enabled pull-up or none.
""".
-spec pulls(map()) -> {ok, [gpio_exp_driver:pull()]} | {error, term()}.
pulls(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_gppu(Bus, Address, Pins) of
        {ok, Low, High} ->
            {ok, [pull_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the polarity inversion of every pin from the IPOL registers.
""".
-spec polarity(map()) -> {ok, [normal | inverted]} | {error, term()}.
polarity(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_ipol(Bus, Address, Pins) of
        {ok, Low, High} ->
            {ok, [pol_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output: the latch is
read, changed in the requested pins' bits and written back, and then the IODIR bits
are cleared the same way - latch first, then direction.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address, pins := PinCount} = State) ->
    case rmw_pair(Bus, Address, olat_reg(PinCount), Pins, Level, PinCount) of
        ok ->
            case rmw_pair(Bus, Address, iodir_reg(PinCount), Pins, 0, PinCount) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output, by a read-modify-write of the IODIR
registers. A pin made an output drives the level its output latch already holds, the
power-on latch until `drive/3` writes it; an input floats.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address, pins := PinCount} = State) ->
    Value =
        case Direction of
            input -> 1;
            output -> 0
        end,
    case rmw_pair(Bus, Address, iodir_reg(PinCount), Pins, Value, PinCount) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Gives every pin of `Pins` the pull `Pull`: a pull-up by a read-modify-write of GPPU,
or `{error, unsupported}` for `none` and for a `down`, which the family has no
resistor for.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) ->
    {ok, map()} | {error, term()}.
set_pulls(_Pins, Pull, _State) when Pull =:= none; Pull =:= down ->
    {error, unsupported};
set_pulls(Pins, up, #{bus := Bus, address := Address, pins := PinCount} = State) ->
    case rmw_pair(Bus, Address, gppu_reg(PinCount), Pins, 1, PinCount) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Makes every pin of `Pins` invert, or stop inverting, the levels it reads, by a
read-modify-write of the IPOL registers.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {ok, map()} | {error, term()}.
set_polarity(Pins, P, #{bus := Bus, address := Address, pins := PinCount} = State) ->
    Value =
        case P of
            normal -> 0;
            inverted -> 1
        end,
    case rmw_pair(Bus, Address, ipol_reg(PinCount), Pins, Value, PinCount) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The first register of the pair a 16-pin part answers, or the single register of
%% the 8-pin part.
-spec reg(atom(), 8 | 16) -> byte().
reg(iodir, 8) ->
    ?REG08_IODIR;
reg(ipol, 8) ->
    ?REG08_IPOL;
reg(gppu, 8) ->
    ?REG08_GPPU;
reg(gpio, 8) ->
    ?REG08_GPIO;
reg(olat, 8) ->
    ?REG08_OLAT;
reg(Name, 16) ->
    case Name of
        iodir -> ?REG_IODIR_A;
        ipol -> ?REG_IPOL_A;
        gppu -> ?REG_GPPU_A;
        gpio -> ?REG_GPIO_A;
        olat -> ?REG_OLAT_A
    end.

-spec iodir_reg(8 | 16) -> byte().
iodir_reg(Pins) -> reg(iodir, Pins).

-spec ipol_reg(8 | 16) -> byte().
ipol_reg(Pins) -> reg(ipol, Pins).

-spec gppu_reg(8 | 16) -> byte().
gppu_reg(Pins) -> reg(gppu, Pins).

-spec olat_reg(8 | 16) -> byte().
olat_reg(Pins) -> reg(olat, Pins).

%% @private
%% Reads a register pair as one two-byte transfer on a 16-pin part, one byte on the
%% 8-pin part, A first.
-spec read_pair(gpio_exp_i2c:bus(), byte(), atom(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_pair(Bus, Address, Name, 8) ->
    case gpio_exp_i2c:read_reg(Bus, Address, reg(Name, 8)) of
        {ok, Low} -> {ok, Low, 0};
        {error, _} = Error -> Error
    end;
read_pair(Bus, Address, Name, 16) ->
    case gpio_exp_i2c:read_regs(Bus, Address, reg(Name, 16), 2) of
        {ok, <<Low, High>>} -> {ok, Low, High};
        {error, _} = Error -> Error
    end.

-spec read_gpio(gpio_exp_i2c:bus(), byte(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_gpio(Bus, Address, Pins) -> read_pair(Bus, Address, gpio, Pins).

-spec read_olat(gpio_exp_i2c:bus(), byte(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_olat(Bus, Address, Pins) -> read_pair(Bus, Address, olat, Pins).

-spec read_iodir(gpio_exp_i2c:bus(), byte(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_iodir(Bus, Address, Pins) -> read_pair(Bus, Address, iodir, Pins).

-spec read_gppu(gpio_exp_i2c:bus(), byte(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_gppu(Bus, Address, Pins) -> read_pair(Bus, Address, gppu, Pins).

-spec read_ipol(gpio_exp_i2c:bus(), byte(), 8 | 16) ->
    {ok, byte(), byte()} | {error, term()}.
read_ipol(Bus, Address, Pins) -> read_pair(Bus, Address, ipol, Pins).

%% @private
%% Read-modify-writes a register pair: on a 16-pin part one two-byte transfer per
%% read and per write, A first; on the 8-pin part one byte. Only the given pins'
%% bits change, the pins of `Pins` above 7 going to the B byte.
-spec rmw_pair(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()], 0 | 1, 8 | 16) ->
    ok | {error, term()}.
rmw_pair(Bus, Address, Register, Pins, Value, 8) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Old} ->
            gpio_exp_i2c:write_reg(
                Bus, Address, Register, gpio_exp_driver:fold_pins(Pins, Value, Old)
            );
        {error, _} = Error ->
            Error
    end;
rmw_pair(Bus, Address, Register, Pins, Value, 16) ->
    case gpio_exp_i2c:read_regs(Bus, Address, Register, 2) of
        {ok, <<Low, High>>} ->
            {LowPins, HighPins} = split_ports(Pins),
            NewLow = gpio_exp_driver:fold_pins(LowPins, Value, Low),
            NewHigh = gpio_exp_driver:fold_pins(HighPins, Value, High),
            gpio_exp_i2c:write_reg(Bus, Address, Register, <<NewLow, NewHigh>>);
        {error, _} = Error ->
            Error
    end.

%% @private
%% The pins of each port, in pin order.
-spec split_ports([non_neg_integer()]) -> {[non_neg_integer()], [non_neg_integer()]}.
split_ports(Pins) ->
    {[Pin || Pin <- Pins, Pin < 8], [Pin - 8 || Pin <- Pins, Pin >= 8]}.

%% @private
-spec bit_of(non_neg_integer(), byte(), byte()) -> 0 | 1.
bit_of(Bit, Low, _High) when Bit < 8 ->
    case Low band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end;
bit_of(Bit, _Low, High) ->
    case High band (1 bsl (Bit - 8)) of
        0 -> 0;
        _ -> 1
    end.

%% @private
%% The driven level of one pin: the latch bit when its IODIR bit says output, else
%% unknown.
-spec driven_of(non_neg_integer(), byte(), byte(), byte(), byte()) -> 0 | 1 | unknown.
driven_of(Bit, LowOut, HighOut, LowDir, HighDir) ->
    IsOutput =
        case Bit < 8 of
            true -> (LowDir band (1 bsl Bit)) =:= 0;
            false -> (HighDir band (1 bsl (Bit - 8))) =:= 0
        end,
    case IsOutput of
        true -> bit_of(Bit, LowOut, HighOut);
        false -> unknown
    end.

%% @private
-spec dir_of(non_neg_integer(), byte(), byte()) -> input | output.
dir_of(Bit, LowDir, HighDir) ->
    case bit_of(Bit, LowDir, HighDir) of
        0 -> output;
        1 -> input
    end.

%% @private
-spec pull_of(non_neg_integer(), byte(), byte()) -> gpio_exp_driver:pull().
pull_of(Bit, Low, High) ->
    case bit_of(Bit, Low, High) of
        0 -> none;
        1 -> up
    end.

%% @private
-spec pol_of(non_neg_integer(), byte(), byte()) -> normal | inverted.
pol_of(Bit, Low, High) ->
    case bit_of(Bit, Low, High) of
        0 -> normal;
        1 -> inverted
    end.
