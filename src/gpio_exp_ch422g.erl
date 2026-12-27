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

-module(gpio_exp_ch422g).

-moduledoc """
The driver of the WCH CH422G, the 12-pin expander of the Waveshare ESP32-S3 display
boards: eight bidirectional pins (0 to 7) and four open-drain-capable output pins (8
to 11).

The chip has no register pointer: each of its four registers answers at its own fixed
7-bit address, and every transaction is one data byte. The configuration names the
WR-SET address, `16#24`, and the other three follow from it:

| Register | Address | R/W | Meaning | Power-on |
|---|---|---|---|---|
| WR-SET | the address, `16#24` | W | bit 0 IO_OE = 1 makes pins 0..7 outputs, bit 2 OD_EN makes pins 8..11 open-drain | `16#00`: pins 0..7 inputs, pins 8..11 push-pull |
| WR-IO | the address + `16#14`, `16#38` | W | the levels of pins 0..7 | - (the pins are inputs; the register's reset value is not specified) |
| WR-OC | the address - 1, `16#23` | W | the levels of pins 8..11 | `16#0F`: high |
| RD-IO | the address + 2, `16#26` | R | the state of pins 0..7: their levels as inputs, their output state as outputs | - |

All three write registers are write-only, so the driven levels live in the shadows
this driver keeps; `reads_back/0` is `false` and the device state machine starts
`unknown`, moving to `tracked` on the first successful drive. At power-on pins 0..7
are inputs and pins 8..11 drive high (the datasheet states no reset value of WR-IO),
and a warm reboot of the board hands the library whatever the last firmware wrote -
the write registers cannot be read back. So `init/1` writes nothing: it reads RD-IO
once to check the device answers, which the chip does whether pins 0..7 are inputs
or outputs, and discards the data; and every register this driver is to write it
writes when it is first asked, from the `initial` bitmap of the configuration (which
defaults to all twelve pins high, the level pins 8..11 drive at power-on) merged
with the request. A register that has been written in this run is
read-modified-written in the shadow from then on.

Reading the actual levels of pins 0..7 works in both modes: while IO_OE is 0 `levels/1`
reads RD-IO for their levels as inputs, while they are outputs it answers the level
they are driven to from the shadow.
The library never switches the port's mode behind the caller's back - the
clear-read-restore dance other drivers do leaves every driven pin floating for the
duration, so making pins 0..7 inputs is always `set_directions/3`'s business. Pins
8..11 can never be read: their actual levels answer `unknown` always, their driven
levels come from the shadow. Pins 8..11 are outputs only: a `set_directions/3` list
that names one answers `{error, unsupported}`.

There is no pull hardware and no polarity register: `pulls/1` and `polarity/1` answer
`{error, unsupported}`.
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

%% The register addresses, relative to the WR-SET address the configuration names.
-define(OC_OFFSET, -1).
-define(READ_OFFSET, 2).
-define(IO_OFFSET, 16#14).

%% The bits of WR-SET.
-define(IO_OE, 2#00000001).
-define(OD_EN, 2#00000100).

-doc """
The write registers cannot be read back: the device state machine starts `unknown`
and moves to `tracked` on the first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Checks the device is here with one bare read of RD-IO, which the chip answers whether
pins 0..7 are inputs or outputs; the data is discarded. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins, initial := Initial}) ->
    case gpio_exp_i2c:read_bytes(Bus, Address + ?READ_OFFSET, 1) of
        {ok, _Data} ->
            {ok, #{bus => Bus, address => Address, pins => Pins, initial => Initial}};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level of pins 0..7 from RD-IO while they are inputs, and answers the level
they are driven to from the shadow while they are outputs, `unknown` where that is
not known; pins 8..11 are never readable and answer `unknown` always. The library
never switches the port's mode behind the caller's back.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
levels(State = #{bus := Bus, address := Address, pins := Pins}) ->
    case maps:find(set, State) of
        {ok, Set} when is_integer(Set), (Set band ?IO_OE) =:= 0 ->
            %% The IO pins are inputs: their levels are what RD-IO answers.
            case gpio_exp_i2c:read_bytes(Bus, Address + ?READ_OFFSET, 1) of
                {ok, <<Levels>>} ->
                    %% The OC pins are never readable.
                    {ok, read_levels(Levels) ++ lists:duplicate(Pins - 8, unknown)};
                {error, _} = Error ->
                    Error
            end;
        {ok, _Set} ->
            %% The IO pins are outputs: the level they are driven to is the shadow's.
            {ok, io_bits(State) ++ lists:duplicate(Pins - 8, unknown)};
        error ->
            {ok, lists:duplicate(Pins, unknown)}
    end.

-doc """
Answers the shadows of the registers this run has written, `unknown` for the pins of
a register it has not.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(State) ->
    {ok, io_bits(State) ++ oc_levels(State)}.

-doc """
Answers the direction of every pin: pins 0..7 from the WR-SET shadow once it has
been written, `unknown` before; pins 8..11 are outputs, always.
""".
-spec directions(map()) -> {ok, [input | output | unknown]}.
directions(State = #{pins := Pins}) ->
    case maps:find(set, State) of
        {ok, Set} when is_integer(Set) ->
            Dir =
                case Set band ?IO_OE of
                    0 -> input;
                    _ -> output
                end,
            {ok, lists:duplicate(8, Dir) ++ lists:duplicate(Pins - 8, output)};
        error ->
            %% The OC pins are outputs whatever WR-SET holds; the IO pins'
            %% direction is what the library cannot know yet.
            {ok, lists:duplicate(8, unknown) ++ lists:duplicate(Pins - 8, output)}
    end.

-doc """
Answers `{error, unsupported}`: the chip has no pull hardware.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the chip has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Drives every pin of `Pins` to `Level`: pins 0..7 by writing WR-IO from its shadow,
pins 8..11 by writing WR-OC from its shadow. The first write of a register is its
`initial` bits with the requested pins' bits changed; WR-SET is written before the
first WR-IO, with IO_OE set, if its shadow is still unknown.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, State = #{bus := Bus, address := Address, initial := Initial}) ->
    {IoPins, OcPins} = split_ports(Pins, State),
    case drive_io(IoPins, Level, Bus, Address, Initial, State) of
        {ok, State1} ->
            case drive_oc(OcPins, Level, Bus, Address, Initial, State1) of
                {ok, State2} -> {ok, State2};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes the pins 0..7 of `Pins` an input or an output by writing WR-SET with the IO_OE
bit, keeping the OD_EN bit the shadow knows. A list that names one of the pins 8..11
answers `{error, unsupported}`: those pins are outputs only.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, State) ->
    case [Pin || Pin <- Pins, Pin >= 8] of
        [] ->
            set_io_direction(Pins, Direction, State);
        _OcPins ->
            {error, unsupported}
    end.

-doc """
Answers `{error, unsupported}`: the chip has no pull hardware.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the chip has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Writes WR-IO for the pins of `IoPins`: from the shadow once this run has written
%% the register, otherwise WR-SET first with IO_OE set, then `initial` with the
%% requested pins' bits changed.
-spec drive_io(
    [non_neg_integer()], 0 | 1, gpio_exp_i2c:bus(), byte(), non_neg_integer(), map()
) ->
    {ok, map()} | {error, term()}.
drive_io([], _Level, _Bus, _Address, _Initial, State) ->
    {ok, State};
drive_io(IoPins, Level, Bus, Address, Initial, State) ->
    case maps:find(io, State) of
        {ok, Io} when is_integer(Io) ->
            drive_io_known(Io, IoPins, Level, Bus, Address, State);
        error ->
            case maps:find(set, State) of
                {ok, Set} when is_integer(Set) ->
                    drive_io_known(Initial band 16#FF, IoPins, Level, Bus, Address, State);
                error ->
                    case gpio_exp_i2c:write_bytes(Bus, Address, <<(?IO_OE)>>) of
                        ok ->
                            drive_io(
                                IoPins, Level, Bus, Address, Initial, State#{set => ?IO_OE}
                            );
                        {error, _} = Error ->
                            Error
                    end
            end
    end.

%% @private
%% The WR-IO write once the shadow is known: change the pins' bits, write, remember.
-spec drive_io_known(gpio_exp_i2c:bus(), [non_neg_integer()], 0 | 1, byte(), byte(), map()) ->
    {ok, map()} | {error, term()}.
drive_io_known(Io0, IoPins, Level, Bus, Address, State) ->
    Io = gpio_exp_driver:fold_pins(IoPins, Level, Io0),
    case gpio_exp_i2c:write_bytes(Bus, Address + ?IO_OFFSET, <<Io>>) of
        ok -> {ok, State#{io => Io}};
        {error, _} = Error -> Error
    end.

%% @private
%% Writes WR-OC for the pins of `OcPins`: from the shadow once this run has written
%% the register, otherwise `initial`'s bits 8..11 with the requested pins' bits
%% changed. Nothing to do when no OC pin is given.
-spec drive_oc(
    [non_neg_integer()], 0 | 1, gpio_exp_i2c:bus(), byte(), non_neg_integer(), map()
) ->
    {ok, map()} | {error, term()}.
drive_oc([], _Level, _Bus, _Address, _Initial, State) ->
    {ok, State};
drive_oc(OcPins, Level, Bus, Address, Initial, State) ->
    Oc0 =
        case maps:find(oc, State) of
            {ok, Oc} when is_integer(Oc) -> Oc;
            error -> (Initial bsr 8) band 16#0F
        end,
    NewOc = gpio_exp_driver:fold_pins(OcPins, Level, Oc0),
    case gpio_exp_i2c:write_bytes(Bus, Address + ?OC_OFFSET, <<NewOc>>) of
        ok -> {ok, State#{oc => NewOc}};
        {error, _} = Error -> Error
    end.

%% @private
%% Writes WR-SET with the IO_OE bit per the direction: keeping the OD_EN bit the
%% shadow knows once this run has written the register, resetting it otherwise.
-spec set_io_direction([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_io_direction(_Pins, Direction, State) ->
    Base =
        case maps:find(set, State) of
            {ok, Known} when is_integer(Known) -> Known;
            error -> 0
        end,
    Set =
        case Direction of
            input -> Base band bnot ?IO_OE;
            output -> Base bor ?IO_OE
        end,
    write_set(Set, State).

%% @private
-spec write_set(byte(), map()) -> {ok, map()} | {error, term()}.
write_set(Set, State = #{bus := Bus, address := Address}) ->
    case gpio_exp_i2c:write_bytes(Bus, Address, <<Set>>) of
        ok -> {ok, State#{set => Set}};
        {error, _} = Error -> Error
    end.

%% @private
%% The levels of pins 0..7 from the IO shadow, eight entries, `unknown` where the
%% register is still unknown (this run has not written WR-IO yet).
-spec io_bits(map()) -> [0 | 1 | unknown].
io_bits(#{io := Io}) when is_integer(Io) ->
    [bit_of(Bit, Io) || Bit <- lists:seq(0, 7)];
io_bits(_State) ->
    lists:duplicate(8, unknown).

%% @private
%% The driven levels of pins 8..11 from the OC shadow, `unknown` where it is still
%% unknown; `driven/1`'s only source for them.
-spec oc_levels(map()) -> [0 | 1 | unknown].
oc_levels(#{pins := Pins, oc := Oc}) when is_integer(Oc) ->
    oc_levels_pins(Pins - 8, Oc);
oc_levels(#{pins := Pins}) ->
    lists:duplicate(Pins - 8, unknown).

-spec oc_levels_pins(pos_integer(), byte()) -> [0 | 1].
oc_levels_pins(Count, Oc) ->
    [bit_of(Bit, Oc) || Bit <- lists:seq(0, Count - 1)].

%% @private
%% The pins of each register, in pin order: pins 0..7 to WR-IO, 8..11 to WR-OC.
-spec split_ports([non_neg_integer()], map()) -> {[non_neg_integer()], [non_neg_integer()]}.
split_ports(Pins, #{pins := PinCount}) ->
    {
        [Pin || Pin <- Pins, Pin < 8],
        [Pin - 8 || Pin <- Pins, Pin >= 8, Pin < PinCount]
    }.

%% @private
%% The levels of pins 0..7 as a read answers them.
-spec read_levels(byte()) -> [0 | 1].
read_levels(Levels) ->
    [bit_of(Bit, Levels) || Bit <- lists:seq(0, 7)].

%% @private
-spec bit_of(non_neg_integer(), byte()) -> 0 | 1.
bit_of(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.
