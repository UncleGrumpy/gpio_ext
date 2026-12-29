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

-module(gpio_exp_tca8418).

-moduledoc """
The driver of the TI TCA8418 keypad scan IC and 18-pin IO expander, at the fixed
address `16#34`.

The 18 pins are eight rows, `ROW0` to `ROW7` (pins 0 to 7), and ten columns,
`COL0` to `COL9` (pins 8 to 17), in three register banks: rows in bank 1,
`COL0` to `COL7` in bank 2 and `COL8` to `COL9` in bank 3. Each register is one byte
and is addressed by a command byte. Auto-increment is off at power-on and this
driver never sets it, so every register is read and written on its own:

| Register | Meaning | Power-on |
|---|---|---|
| `16#14` to `16#16` | GPIO data status, the actual pin levels | - |
| `16#17` to `16#19` | GPIO data out, the output latch, readable | `16#00` |
| `16#23` to `16#25` | GPIO data direction, 0 = input, 1 = output | `16#00`, all inputs |
| `16#2C` to `16#2E` | GPIO pull-up disable, 0 = enabled, 1 = disabled | `16#00`, all enabled |

Every pin powers up as an input with its pull-up enabled and its output latch low.
The IC has pull-ups only: `pulls/1` answers `up` or `none`, `set_pulls/3` accepts
both and answers `{error, unsupported}` for `down`. There is no polarity register:
`polarity/1` and `set_polarity/3` answer `{error, unsupported}`.

The keypad scan engine is not used. `KP_GPIO1` to `KP_GPIO3`, the configuration
register and the key event registers are never touched; the pins power up in GPIO
mode, the reset default. A pin another firmware left in keypad mode does not act as
a GPIO.

Driving a pin is a read-modify-write of the output latch followed by its direction
bit set - latch first, then direction, so the pin never glitches - and only the
requested pins' bits change, so the other pins keep their levels across warm reboots
and shared chips. A pin made an output drives the level its output latch already
holds, the power-on latch until `drive/3` writes it; an input is pulled up or
floating as `set_pulls/3` left it. The data status registers, from which `levels/1`
reads, return their default values until an input changes while debouncing is
enabled; the datasheet notes that initial pin states can be read by disabling
debouncing, which this driver never does.

`init/1` reads the first direction register once to check the device answers, and
writes nothing.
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

%% The first register of each three-register bank: bank 1 covers pins 0 to 7,
%% bank 2 pins 8 to 15 and bank 3 pins 16 to 17.
-define(REG_STATUS1, 16#14).
-define(REG_OUT1, 16#17).
-define(REG_DIR1, 16#23).
-define(REG_PULL1, 16#2C).

-doc """
The IC reads its output latch back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of the first direction register, and
remembers the pin count. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_DIR1) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin from the three GPIO data status registers.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_bank(Bus, Address, ?REG_STATUS1) of
        {ok, Word} ->
            {ok, [bit_of(Pin, Word) || Pin <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level every pin is driven to from the output latches, gated by the
direction registers: an input pin has no driven level and answers `unknown`.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_bank(Bus, Address, ?REG_OUT1) of
        {ok, Out} ->
            case read_bank(Bus, Address, ?REG_DIR1) of
                {ok, Dir} ->
                    {ok, [driven_of(Pin, Out, Dir) || Pin <- lists:seq(0, Pins - 1)]};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the three direction registers.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_bank(Bus, Address, ?REG_DIR1) of
        {ok, Dir} ->
            {ok, [direction_of(Pin, Dir) || Pin <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the pull of every pin from the pull-up disable registers: a clear bit is a
pull-up, a set bit is no pull.
""".
-spec pulls(map()) -> {ok, [gpio_exp_driver:pull()]} | {error, term()}.
pulls(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_bank(Bus, Address, ?REG_PULL1) of
        {ok, Pull} ->
            {ok, [pull_of(Pin, Pull) || Pin <- lists:seq(0, Pins - 1)]};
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
Drives every pin of `Pins` to `Level` and makes each of them an output: the output
latch bits are read, changed and written for every bank the pins touch, then the
direction bits are set the same way - latch first, then direction.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address} = State) ->
    case rmw_banks(Bus, Address, ?REG_OUT1, Pins, Level) of
        ok ->
            case rmw_banks(Bus, Address, ?REG_DIR1, Pins, 1) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output, by a read-modify-write of the
direction registers for the banks the pins touch. A pin made an output drives the
level its output latch already holds, the power-on latch until `drive/3` writes
it; an input is pulled up or floating as `set_pulls/3` left it.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address} = State) ->
    Value =
        case Direction of
            input -> 0;
            output -> 1
        end,
    case rmw_banks(Bus, Address, ?REG_DIR1, Pins, Value) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Gives every pin of `Pins` the pull `Pull`: `up` clears the pull-up disable bit and
`none` sets it; `down` answers `{error, unsupported}`, as the IC has pull-ups
only.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) ->
    {ok, map()} | {error, term()}.
set_pulls(_Pins, down, _State) ->
    {error, unsupported};
set_pulls(Pins, up, #{bus := Bus, address := Address} = State) ->
    case rmw_banks(Bus, Address, ?REG_PULL1, Pins, 0) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end;
set_pulls(Pins, none, #{bus := Bus, address := Address} = State) ->
    case rmw_banks(Bus, Address, ?REG_PULL1, Pins, 1) of
        ok -> {ok, State};
        {error, _} = Error -> Error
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
%% Reads the three consecutive bank registers, lowest bank first, and returns
%% their bits as one word: bit 0 to 7 from bank 1, 8 to 15 from bank 2 and 16 to 17
%% from bank 3.
-spec read_bank(gpio_exp_i2c:bus(), byte(), byte()) ->
    {ok, non_neg_integer()} | {error, term()}.
read_bank(Bus, Address, Base) ->
    case read_registers(Bus, Address, Base, 3, []) of
        {ok, [B0, B1, B2]} -> {ok, B0 bor (B1 bsl 8) bor (B2 bsl 16)};
        {error, _} = Error -> Error
    end.

%% @private
%% Reads registers one at a time: this IC's auto-increment is off by default and
%% the driver never turns it on.
-spec read_registers(gpio_exp_i2c:bus(), byte(), byte(), non_neg_integer(), [byte()]) ->
    {ok, [byte()]} | {error, term()}.
read_registers(_Bus, _Address, _Register, 0, Acc) ->
    {ok, lists:reverse(Acc)};
read_registers(Bus, Address, Register, Count, Acc) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Byte} -> read_registers(Bus, Address, Register + 1, Count - 1, [Byte | Acc]);
        {error, _} = Error -> Error
    end.

%% @private
%% Read-modify-writes one register in each bank the pins touch, bank 1 first.
-spec rmw_banks(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()], 0 | 1) ->
    ok | {error, term()}.
rmw_banks(Bus, Address, Base, Pins, Value) ->
    Banks = [
        {0, [Pin || Pin <- Pins, Pin < 8]},
        {1, [Pin - 8 || Pin <- Pins, Pin >= 8, Pin < 16]},
        {2, [Pin - 16 || Pin <- Pins, Pin >= 16]}
    ],
    rmw_bank_list(Bus, Address, Base, Banks, Value).

%% @private
-spec rmw_bank_list(
    gpio_exp_i2c:bus(), byte(), byte(), [{0..2, [non_neg_integer()]}], 0 | 1
) ->
    ok | {error, term()}.
rmw_bank_list(_Bus, _Address, _Base, [], _Value) ->
    ok;
rmw_bank_list(Bus, Address, Base, [{_Bank, []} | Rest], Value) ->
    rmw_bank_list(Bus, Address, Base, Rest, Value);
rmw_bank_list(Bus, Address, Base, [{Bank, Bits} | Rest], Value) ->
    case rmw(Bus, Address, Base + Bank, Bits, Value) of
        ok -> rmw_bank_list(Bus, Address, Base, Rest, Value);
        {error, _} = Error -> Error
    end.

%% @private
%% Reads, changes the pins' bits and writes one register.
-spec rmw(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()], 0 | 1) ->
    ok | {error, term()}.
rmw(Bus, Address, Register, Bits, Value) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Old} ->
            gpio_exp_i2c:write_reg(
                Bus, Address, Register, gpio_exp_driver:fold_pins(Bits, Value, Old)
            );
        {error, _} = Error ->
            Error
    end.

%% @private
-spec bit_of(non_neg_integer(), non_neg_integer()) -> 0 | 1.
bit_of(Pin, Word) ->
    case Word band (1 bsl Pin) of
        0 -> 0;
        _ -> 1
    end.

%% @private
%% The driven level of one pin: the output latch bit when its direction bit says
%% output, else unknown.
-spec driven_of(non_neg_integer(), non_neg_integer(), non_neg_integer()) ->
    0 | 1 | unknown.
driven_of(Pin, Out, Dir) ->
    case bit_of(Pin, Dir) of
        1 -> bit_of(Pin, Out);
        0 -> unknown
    end.

%% @private
-spec direction_of(non_neg_integer(), non_neg_integer()) -> input | output.
direction_of(Pin, Dir) ->
    case bit_of(Pin, Dir) of
        1 -> output;
        0 -> input
    end.

%% @private
-spec pull_of(non_neg_integer(), non_neg_integer()) -> up | none.
pull_of(Pin, Pull) ->
    case bit_of(Pin, Pull) of
        0 -> up;
        1 -> none
    end.
