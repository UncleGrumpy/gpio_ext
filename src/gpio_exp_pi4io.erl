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

-module(gpio_exp_pi4io).

-moduledoc """
The driver of the Diodes PI4IOE5V6408, an 8-bit IO expander with per-pin pulls.

The IC has eight pins and one ADDR pin, which picks exactly one of the two addresses
`16#43` (low) and `16#44` (high); the M5Stack Tab5 carries one of each. Its registers
sit at the odd addresses `16#01` to `16#13`, one byte each, and the ones this driver
touches are:

| Register | Meaning | Power-on |
|---|---|---|
| `16#03` | direction, 1 = output | inputs |
| `16#05` | output latch, readable | `16#00` |
| `16#07` | output high-impedance, 1 = the driver is off | `16#FF` |
| `16#0B` | pull enable, 1 = on | `16#FF` |
| `16#0D` | pull select, 1 = up, 0 = down | `16#00` |
| `16#0F` | input status: input pins only, a driven output reads 0 | - |

So a pin powers up as an input pulled down by its pull resistor, and the pins the
library never configures keep the pulls the last firmware left them with. This driver
never writes the pull registers on its own: `pulls/1` reads them as they are, and
`set_pulls/3` changes only the pins it is given.

Driving a pin is three read-modify-writes in the order the datasheet's output stage
wants: the latch bit first, then the high-impedance bit off, then the direction bit to
output. Only the requested pin's bits change, so the other pins keep their levels
across warm reboots and when other code shares the chip; a driven output left
high-impedance (direction output, driver off) has no known level and answers `unknown`
until it is driven. The IC has no polarity register, so `polarity/1` and
`set_polarity/3` answer `{error, unsupported}`.

`init/1` reads the direction register once to check the device answers, and writes
nothing: starting the library never glitches a pin other firmware left driven.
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

%% The registers the driver touches, one byte each.
-define(REG_DIR, 16#03).
-define(REG_LATCH, 16#05).
-define(REG_HIZ, 16#07).
-define(REG_PULL_EN, 16#0B).
-define(REG_PULL_SEL, 16#0D).
-define(REG_INPUT, 16#0F).

-doc """
The IC reads its output latch back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of the direction register, and remembers the
pin count. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_DIR) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin: the input status for the pins that are not
driven, the latch for the ones that are, `unknown` for a driven output left
high-impedance.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
levels(State) ->
    case
        read_regs(State, [{?REG_INPUT, in}, {?REG_DIR, dir}, {?REG_LATCH, out}, {?REG_HIZ, hiz}])
    of
        {ok, Registers} ->
            #{in := In, dir := Dir, out := Out, hiz := HiZ} = Registers,
            {ok, [level_of(Bit, In, Dir, Out, HiZ) || Bit <- lists:seq(0, 7)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level every pin is driven to: the latch bit of a pin whose driver is on,
`unknown` for an input and for a driven output left high-impedance.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(State) ->
    case read_regs(State, [{?REG_DIR, dir}, {?REG_LATCH, out}, {?REG_HIZ, hiz}]) of
        {ok, Registers} ->
            #{dir := Dir, out := Out, hiz := HiZ} = Registers,
            {ok, [driven_of(Bit, Dir, Out, HiZ) || Bit <- lists:seq(0, 7)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the direction register.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(State) ->
    case read_regs(State, [{?REG_DIR, dir}]) of
        {ok, #{dir := Dir}} ->
            {ok, [dir_of(Bit, Dir) || Bit <- lists:seq(0, 7)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the pull of every pin from the pull registers.
""".
-spec pulls(map()) -> {ok, [gpio_exp_driver:pull()]} | {error, term()}.
pulls(State) ->
    case read_regs(State, [{?REG_PULL_EN, pull_en}, {?REG_PULL_SEL, pull_sel}]) of
        {ok, #{pull_en := En, pull_sel := Sel}} ->
            {ok, [pull_of(Bit, En, Sel) || Bit <- lists:seq(0, 7)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers `{error, unsupported}`: the IC has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output, in the
glitch-free order: the latch bits first, then the high-impedance bits off, then the
direction bits to output. Each register is read, changed in the requested pins' bits
and written back, so the other pins keep their levels.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, State) ->
    case rmw(State, ?REG_LATCH, Pins, Level) of
        ok ->
            case clear_bits(State, ?REG_HIZ, Pins) of
                ok ->
                    case set_bits(State, ?REG_DIR, Pins) of
                        ok -> {ok, State};
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output.

An input is made by clearing the direction bit, and its high-impedance bit is set with
it, so the driver cannot fight the line. An output is made by setting the direction bit;
the high-impedance register is left as it is, so a pin whose driver is still held off
has an `unknown` level until `drive/3` runs, and one whose driver is on drives the
level of its latch.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, input, State) ->
    case clear_bits(State, ?REG_DIR, Pins) of
        ok ->
            case set_bits(State, ?REG_HIZ, Pins) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end;
set_directions(Pins, output, State) ->
    case set_bits(State, ?REG_DIR, Pins) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Gives every pin of `Pins` the pull `Pull`: the select bit first, then the enable bit,
so a pull never comes on pointing the wrong way.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) ->
    {ok, map()} | {error, term()}.
set_pulls(Pins, Pull, State) ->
    Sel =
        case Pull of
            none -> clear_bits(State, ?REG_PULL_SEL, Pins);
            down -> clear_bits(State, ?REG_PULL_SEL, Pins);
            up -> set_bits(State, ?REG_PULL_SEL, Pins)
        end,
    case Sel of
        ok ->
            En =
                case Pull of
                    none -> clear_bits(State, ?REG_PULL_EN, Pins);
                    _ -> set_bits(State, ?REG_PULL_EN, Pins)
                end,
            case En of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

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
%% Reads the registers of `Wanted`, each as one byte, as a map from the tag to the
%% byte.
-spec read_regs(map(), [{byte(), atom()}]) -> {ok, map()} | {error, term()}.
read_regs(#{bus := Bus, address := Address}, Wanted) ->
    read_regs(Bus, Address, Wanted, #{}).

-spec read_regs(gpio_exp_i2c:bus(), byte(), [{byte(), atom()}], map()) ->
    {ok, map()} | {error, term()}.
read_regs(_Bus, _Address, [], Done) ->
    {ok, Done};
read_regs(Bus, Address, [{Register, Tag} | Rest], Done) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Byte} -> read_regs(Bus, Address, Rest, Done#{Tag => Byte});
        {error, _} = Error -> Error
    end.

%% @private
%% The level of one pin: a driven output reads its latch, an input reads the input
%% status, a driven output left high-impedance cannot be known.
-spec level_of(non_neg_integer(), byte(), byte(), byte(), byte()) -> 0 | 1 | unknown.
level_of(Bit, In, Dir, Out, HiZ) ->
    case {bit_of(Bit, Dir), bit_of(Bit, HiZ)} of
        {0, _} -> bit_of(Bit, In);
        {1, 0} -> bit_of(Bit, Out);
        _ -> unknown
    end.

%% @private
%% The driven level of one pin: the latch bit when its driver is on, else unknown.
-spec driven_of(non_neg_integer(), byte(), byte(), byte()) -> 0 | 1 | unknown.
driven_of(Bit, Dir, Out, HiZ) ->
    case {bit_of(Bit, Dir), bit_of(Bit, HiZ)} of
        {1, 0} -> bit_of(Bit, Out);
        _ -> unknown
    end.

%% @private
-spec dir_of(non_neg_integer(), byte()) -> input | output.
dir_of(Bit, Dir) ->
    case bit_of(Bit, Dir) of
        0 -> input;
        1 -> output
    end.

%% @private
-spec pull_of(non_neg_integer(), byte(), byte()) -> gpio_exp_driver:pull().
pull_of(Bit, En, Sel) ->
    case bit_of(Bit, En) of
        0 ->
            none;
        1 ->
            case bit_of(Bit, Sel) of
                0 -> down;
                1 -> up
            end
    end.

%% @private
-spec bit_of(non_neg_integer(), byte()) -> 0 | 1.
bit_of(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.

%% @private
%% Read-modify-writes one register: sets or clears the pins' bits to `Value`.
-spec rmw(map(), byte(), [non_neg_integer()], 0 | 1) -> ok | {error, term()}.
rmw(#{bus := Bus, address := Address}, Register, Pins, Value) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Old} ->
            gpio_exp_i2c:write_reg(
                Bus, Address, Register, gpio_exp_driver:fold_pins(Pins, Value, Old)
            );
        {error, _} = Error ->
            Error
    end.

%% @private
%% Sets the pins' bits in one register, read-modify-write.
-spec set_bits(map(), byte(), [non_neg_integer()]) -> ok | {error, term()}.
set_bits(State, Register, Pins) ->
    rmw(State, Register, Pins, 1).

%% @private
%% Clears the pins' bits in one register, read-modify-write.
-spec clear_bits(map(), byte(), [non_neg_integer()]) -> ok | {error, term()}.
clear_bits(State, Register, Pins) ->
    rmw(State, Register, Pins, 0).
