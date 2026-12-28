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

-module(gpio_exp_hc165).

-moduledoc """
The driver of the TI 74HC165 8-bit parallel-in/serial-out shift register, datasheet
SCLS116H.

The 74HC165 is an input expander with no outputs: a parallel load captures the eight
inputs, and clock edges shift them out of QH toward the MCU. The MCU reads `QH` on the
`data` line, drives `clk` and `load`, and leaves `clk_inh` tied low; `clk_inh` is not
configurable. A chain feeds each chip's QH to the next chip's SER, with chip 0's SER tied
low: that is the board's wiring, not the driver's. Pin 0 is input A, pin 7 is input H,
and chip 0 is the chip whose QH the MCU reads.

## Lines and pins

| Role | Required | Direction | Meaning |
|---|---|---|---|
| `data` | yes | input | the MCU reads QH here |
| `clk` | yes | output | shift-register clock, rising edge shifts data toward QH |
| `load` | yes | output | parallel load, asynchronous and overriding |

The lines are driven and read only through `m:gpio_exp_gpio`. Pin `n` belongs to chip
`c = n div 8`, which faces the MCU first, and within that chip counts from input A at
`0` to input H at `7`.

## Read sequence and quirks

`init/1` makes `clk` and `load` outputs and `data` an input, in that order, and drives
nothing so no line glitches at start.

`levels/1` follows the sheet's read sequence: pulse `load` low then high; read `data`,
which is input H of chip 0 (pin 7); then, between the remaining reads, pulse `clk` and
read `data` again. Read `j` answers chip `(j - 1) div 8`, within-chip position
`(j - 1) rem 8` counted from H, which is pin `8 * c + (7 - p)`. A read makes `8 * chips`
reads and `8 * chips - 1` clock pulses, so the last read is input A of the last chip,
pin 0.

The part has no outputs: `driven/1` answers `unknown` for every pin, `drive/3` answers
`{error, unsupported}`, and `directions/1` answers `input` for every pin. It has no pull
hardware, no polarity register and no per-pin direction, so `pulls/1`, `polarity/1`,
`set_pulls/3`, `set_polarity/3` and `set_directions/3` answer `{error, unsupported}`. The
`initial` bitmap of the configuration is not used.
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
The part keeps no output state: the device starts `unknown` and moves to `tracked` on
the first successful drive, which this part never accepts.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Makes `clk` and `load` outputs and `data` an input, in that order, driving nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, lines := Lines, pins := Pins, chips := Chips}) ->
    case prepare(Bus, Lines) of
        ok ->
            {ok, #{bus => Bus, lines => Lines, pins => Pins, chips => Chips}};
        {error, _} = Error ->
            Error
    end.

-doc """
Pulses `load` once, then reads the inputs as QH shifts them out, one read per pin.

The first read precedes any clock and yields input H of chip 0 (pin 7); every later read
follows a `clk` pulse, and the last read yields input A of the last chip (pin 0).
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
levels(#{bus := Bus, lines := Lines, pins := Pins}) ->
    case pulse(Bus, maps:get(load, Lines)) of
        ok -> read_pins(Bus, Lines, Pins);
        {error, _} = Error -> Error
    end.

-doc """
Answers `unknown` for every pin: the part has no outputs.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, unknown)}.

-doc """
Answers `input` for every pin: the part's pins are inputs only.
""".
-spec directions(map()) -> {ok, [input | output]}.
directions(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, input)}.

-doc """
Answers `{error, unsupported}`: the part has no pull hardware.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the part has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the part has no outputs.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {error, unsupported}.
drive(_Pins, _Level, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the part has no per-pin direction.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {error, unsupported}.
set_directions(_Pins, _Direction, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the part has no pull hardware.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the part has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) -> {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Sets clk and load to output and data to input, in that order.
-spec prepare(gpio_exp_gpio:handle(), map()) -> ok | {error, term()}.
prepare(Bus, Lines) ->
    case gpio_exp_gpio:set_direction(Bus, maps:get(clk, Lines), output) of
        ok ->
            case gpio_exp_gpio:set_direction(Bus, maps:get(load, Lines), output) of
                ok -> gpio_exp_gpio:set_direction(Bus, maps:get(data, Lines), input);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
%% A pulse is the line low then high, a rising edge with no prior state assumed.
-spec pulse(gpio_exp_gpio:handle(), gpio_exp_gpio:line()) -> ok | {error, term()}.
pulse(Bus, Line) ->
    case gpio_exp_gpio:set_level(Bus, Line, 0) of
        ok -> gpio_exp_gpio:set_level(Bus, Line, 1);
        {error, _} = Error -> Error
    end.

%% @private
%% Reads the first input before any clock, then the rest, clocking before each read.
-spec read_pins(gpio_exp_gpio:handle(), map(), pos_integer()) ->
    {ok, [0 | 1 | unknown]} | {error, term()}.
read_pins(Bus, Lines, Pins) ->
    DataLine = maps:get(data, Lines),
    case gpio_exp_gpio:read(Bus, DataLine) of
        {ok, First} ->
            read_rest(Bus, Lines, Pins, 2, #{pin_of(1) => First});
        {error, _} = Error ->
            Error
    end.

%% @private
%% Reads pin `J` after a clock pulse, counting `J` up to `Pins`, then orders the map from
%% pin 0 to pin `Pins - 1`.
-spec read_rest(gpio_exp_gpio:handle(), map(), pos_integer(), pos_integer(), map()) ->
    {ok, [0 | 1 | unknown]} | {error, term()}.
read_rest(_Bus, _Lines, Pins, J, Read) when J > Pins ->
    {ok, [maps:get(Pin, Read) || Pin <- lists:seq(0, Pins - 1)]};
read_rest(Bus, Lines, Pins, J, Read) ->
    case pulse(Bus, maps:get(clk, Lines)) of
        ok ->
            case gpio_exp_gpio:read(Bus, maps:get(data, Lines)) of
                {ok, Level} ->
                    read_rest(Bus, Lines, Pins, J + 1, Read#{pin_of(J) => Level});
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
%% The pin a read answers: chip `(J - 1) div 8`, within the chip position `(J - 1) rem
%% 8` counted from H, so the pin is `8 * C + (7 - P)`.
-spec pin_of(pos_integer()) -> non_neg_integer().
pin_of(J) ->
    C = (J - 1) div 8,
    P = (J - 1) rem 8,
    8 * C + (7 - P).
