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

-module(gpio_exp_ch32v003).

-moduledoc """
The driver of a WCH CH32V003 running Waveshare's expander firmware, the output
expander of the Waveshare ESP32-S3-CAM.

The firmware is not a register file: every transaction is a two-byte write of a
command byte and a value, at one fixed address, `16#24`:

| Command | Meaning | Written by |
|---|---|---|
| `16#02` | direction mask, 1 = output, all eight pins | this driver |
| `16#03` | output byte, all eight pins at once | this driver |
| `16#04` | an input read the vendor code defines | never: measured as not answering |

So the chip is treated as unreadable, and the driven levels live in the shadow this
driver keeps. `init/1` writes `16#02 = 16#FF` - all pins outputs, the vendor's own
init - and nothing else, so the latch the chip holds is left as it is. Until the first
drive of this run has written `16#03`, every level answers `unknown`; the first drive
bases the shadow on the `initial` bitmap of the configuration (the vendor assumes all
pins low, which is the default), and every drive after it changes only the pins it is
given - but always writes the whole byte, the chip taking no fewer.

A restart of the device process runs `init/1` again: the shadow starts over, the
device comes back `unknown`, and the first drive after a restart sets every pin it
does not drive to its `initial` bit. Set `initial` to the levels your board needs,
and re-drive the pins you care about, after any restart.

The direction mask is written only by `init/1` and by `set_directions/3`; a drive
does not touch it, because `init/1` has already made every pin an output. The
firmware's PWM (`16#05`) and ADC (`16#06`) are out of scope, there is no pull
configuration, and no polarity register: `pulls/1` and `polarity/1` answer `{error,
unsupported}`.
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

%% The commands of the firmware, the first byte of every two-byte write.
-define(CMD_DIR, 16#02).
-define(CMD_OUT, 16#03).

-doc """
The chip answers no reads: the device state machine starts `unknown` and moves to
`tracked` on the first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Makes all eight pins outputs with one write to the direction command, and starts the
shadow unknown.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins, initial := Initial}) ->
    case gpio_exp_i2c:write_reg(Bus, Address, ?CMD_DIR, 16#FF) of
        ok ->
            {ok, #{
                bus => Bus,
                address => Address,
                pins => Pins,
                initial => Initial,
                dir => 16#FF
            }};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the shadow once the first drive succeeded, `unknown` for every pin before.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]}.
levels(#{pins := Pins, out := Out}) when is_integer(Out) ->
    {ok, [bit_of(Bit, Out) || Bit <- lists:seq(0, Pins - 1)]};
levels(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, unknown)}.

-doc """
The same answer `levels/1` gives: the shadow is all this chip can know.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(State) ->
    levels(State).

-doc """
Answers the direction of every pin from the shadow of the direction mask.
""".
-spec directions(map()) -> {ok, [input | output]}.
directions(#{pins := Pins, dir := Dir}) ->
    {ok, [dir_of(Bit, Dir) || Bit <- lists:seq(0, Pins - 1)]}.

-doc """
Answers `{error, unsupported}`: the firmware has no pull configuration.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the firmware has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Changes the shadow and writes the whole output byte from it. The first drive of this
run bases the shadow on the `initial` bitmap.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address, initial := Initial} = State) ->
    Out0 =
        case maps:find(out, State) of
            {ok, Known} when is_integer(Known) -> Known;
            error -> Initial
        end,
    Out = gpio_exp_driver:fold_pins(Pins, Level, Out0),
    case gpio_exp_i2c:write_reg(Bus, Address, ?CMD_OUT, Out) of
        ok -> {ok, State#{out => Out}};
        {error, _} = Error -> Error
    end.

-doc """
Changes the shadow of the direction mask and writes the whole mask: 1 = output,
0 = input.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, Direction, #{bus := Bus, address := Address, dir := Dir0} = State) ->
    Bit =
        case Direction of
            input -> 0;
            output -> 1
        end,
    Dir = gpio_exp_driver:fold_pins(Pins, Bit, Dir0),
    case gpio_exp_i2c:write_reg(Bus, Address, ?CMD_DIR, Dir) of
        ok -> {ok, State#{dir => Dir}};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the firmware has no pull configuration.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the firmware has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
-spec bit_of(non_neg_integer(), byte()) -> 0 | 1.
bit_of(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.

%% @private
-spec dir_of(non_neg_integer(), byte()) -> input | output.
dir_of(Bit, Dir) ->
    case bit_of(Bit, Dir) of
        0 -> input;
        1 -> output
    end.
