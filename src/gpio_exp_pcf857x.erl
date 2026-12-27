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

-module(gpio_exp_pcf857x).

-moduledoc """
The driver of the quasi-bidirectional expanders: the NXP PCF8574 and PCF8574A (8
pins) and the PCF8575 (16 pins).

These ICs have no register file at all: one address per device, and the first byte of
every transaction is data. A write latches the pins; a read answers the actual pin
levels. Each pin is one bit that is both its direction and its level: a bit latched 0
drives the pin low, a bit latched 1 lets it float high through the chip's weak pull-up
current source, which is what makes the pin usable as an input. The latch cannot be
read back, so the driven levels live in the shadow this driver keeps; `reads_back/0`
is `false` and the device state machine starts `unknown`, moving to `tracked` on the
first successful drive.

The PCF8574 and PCF8574A sit at `16#20` to `16#27` and `16#38` to `16#3F`, one byte
per transaction. The PCF8575 sits at `16#20` to `16#27` and always transfers two
bytes, port 0 (pins 0 to 7) first. `init/1` reads the port once - presence plus the
actual levels - and writes nothing, so the pins are left exactly as the last firmware
latched them. Until the first drive of this run, the driven levels and the directions
answer `unknown`; the first drive bases the shadow on the `initial` bitmap of the
configuration, which defaults to all ones: the chip's power-on state, every pin a
weak high and nothing driven.

Writes never follow a read: a pin latched high that an external signal pulls low
reads 0, and writing that 0 back would drive it low for good. The shadow is the only
truth the library writes from, the discipline the Linux and ESPHome drivers keep too.

There is no pull configuration and no polarity register: `pulls/1` and `polarity/1`
answer `{error, unsupported}`. A pin the board needs firm and high wants an external
pull-up; the chip's weak high is a current source, not a driver.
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

-doc """
The latch cannot be read back: the device state machine starts `unknown` and moves to
`tracked` on the first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Checks the device is here with one bare read of the port, and remembers the pin count
and the port width. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins, initial := Initial}) ->
    case read_port(Bus, Address, Pins) of
        {ok, _Levels} ->
            {ok, #{bus => Bus, address => Address, pins => Pins, initial => Initial}};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the actual level of every pin with one bare read of the port.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_port(Bus, Address, Pins) of
        {ok, Levels} -> {ok, Levels};
        {error, _} = Error -> Error
    end.

-doc """
Answers the shadow once the first drive succeeded, `unknown` for every pin before.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(#{pins := Pins, out := Out}) when is_integer(Out) ->
    {ok, [bit_of(Bit, Out band 16#FF, Out bsr 8) || Bit <- lists:seq(0, Pins - 1)]};
driven(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, unknown)}.

-doc """
Derives the direction of every pin from the shadow: a pin latched low is an output, a
pin latched high is an input. Before the first drive, every pin answers `unknown`.
""".
-spec directions(map()) -> {ok, [input | output | unknown]}.
directions(#{pins := Pins, out := Out}) when is_integer(Out) ->
    {ok, [dir_of(Bit, Out) || Bit <- lists:seq(0, Pins - 1)]};
directions(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, unknown)}.

-doc """
Answers `{error, unsupported}`: the IC has no pull configuration.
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
Changes the shadow and writes the whole port from it. The first drive of this run
bases the shadow on the `initial` bitmap, which defaults to the chip's power-on state
of all ones.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address, initial := Initial} = State) ->
    Out0 =
        case maps:find(out, State) of
            {ok, Known} when is_integer(Known) -> Known;
            error -> Initial
        end,
    Out = gpio_exp_driver:fold_pins(Pins, Level, Out0),
    case write_port(Bus, Address, Out, maps:get(pins, State)) of
        ok -> {ok, State#{out => Out}};
        {error, _} = Error -> Error
    end.

-doc """
Latches the pins of `Pins` high (an input, weakly pulled up) or low (an output,
driven), by a read-modify-write of the shadow and a whole-port write.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address, initial := Initial} = State) ->
    Out0 =
        case maps:find(out, State) of
            {ok, Known} when is_integer(Known) -> Known;
            error -> Initial
        end,
    Bit =
        case Direction of
            input -> 1;
            output -> 0
        end,
    Out = gpio_exp_driver:fold_pins(Pins, Bit, Out0),
    case write_port(Bus, Address, Out, maps:get(pins, State)) of
        ok -> {ok, State#{out => Out}};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the IC has no pull configuration.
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
%% One bare read of the port: one byte on the 8-pin parts, two with port 0 first on
%% the PCF8575.
-spec read_port(gpio_exp_i2c:bus(), byte(), pos_integer()) ->
    {ok, [0 | 1]} | {error, term()}.
read_port(Bus, Address, Pins) ->
    case gpio_exp_i2c:read_bytes(Bus, Address, bytes_of(Pins)) of
        {ok, Data} ->
            Low = binary:first(Data),
            High = high_of(Data, Pins),
            {ok, [bit_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

%% @private
%% One bare write of the whole port: one byte, or two with port 0 first.
-spec write_port(gpio_exp_i2c:bus(), byte(), non_neg_integer(), pos_integer()) ->
    ok | {error, term()}.
write_port(Bus, Address, Out, Pins) ->
    gpio_exp_i2c:write_bytes(Bus, Address, data_of(Out, Pins)).

%% @private
%% The bytes a transfer carries for a pin count.
-spec bytes_of(pos_integer()) -> pos_integer().
bytes_of(Pins) when Pins > 8 -> 2;
bytes_of(_Pins) -> 1.

%% @private
%% The second byte of a two-byte transfer, 0 for the one-byte parts.
-spec high_of(binary(), pos_integer()) -> byte().
high_of(Data, Pins) when Pins > 8 ->
    binary:at(Data, 1);
high_of(_Data, _Pins) ->
    0.

%% @private
%% The data a transfer carries for an output bitmap: one byte on the 8-pin parts,
%% two with port 0 first on the PCF8575.
-spec data_of(non_neg_integer(), pos_integer()) -> binary().
data_of(Out, Pins) when Pins > 8 ->
    <<(Out band 16#FF), ((Out bsr 8) band 16#FF)>>;
data_of(Out, _Pins) ->
    <<Out>>.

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
-spec dir_of(non_neg_integer(), non_neg_integer()) -> input | output.
dir_of(Bit, Out) ->
    case bit_of(Bit, Out band 16#FF, Out bsr 8) of
        0 -> output;
        1 -> input
    end.
