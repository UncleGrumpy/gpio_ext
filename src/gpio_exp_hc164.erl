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

-module(gpio_exp_hc164).

-moduledoc """
The driver of the TI 74HC164 8-bit shift register, datasheet SCLS115G.

The 74HC164 is a 74HC595 without a latch: its outputs move during every shift, so a write
is visible on all pins in the middle of the transfer. That is the chip's nature; the
driver does not hide it and sends the whole shadow byte on every drive. The part has a
single eight-pin byte and takes single chips only: the sheet's cascade wiring is not
verified here, so `init/1` refuses any `chips` other than `1` with `{error,
{invalid_value, chips, Chips}}`.

## Lines and pins

| Role | Required | Meaning |
|---|---|---|
| `data` | yes | the A input; the board ties B high or to the same line, and the A and B AND gate makes either wiring work |
| `clk` | yes | shift-register clock, rising edge shifts one stage toward the outputs |
| `clr` | no | active-low asynchronous clear |

The lines are driven only through `m:gpio_exp_gpio`. Pin `n` is bit `n` of the shadow;
the byte is shifted MSB first so the last bit sent lands on the last stage and pin 0 is
bit 0.

## Power-on and quirks

The sheet defines no power-on reset, so `init/1` sets every named line an output in the
order `data`, `clk`, `clr` and pulses `clr` when it is named. The shadow starts at `0`
with `clr` and is `unknown` without it. A drive on an unknown shadow starts the shadow at
`0` with the driven pins set: the whole byte goes out, so the bits the caller did not
name go out low, and from then on the shadow is known.

`levels/1` and `driven/1` both answer the shadow's bits, `unknown` for every pin while
the shadow is not known. The part has no pull hardware, no polarity register and no
per-pin direction: `pulls/1`, `polarity/1`, `set_pulls/3`, `set_polarity/3` and
`set_directions/3` answer `{error, unsupported}`, and `directions/1` answers `output` for
every pin. The `initial` bitmap of the configuration is not used: the driver's own
bring-up defines the base.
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
The part cannot be read back: the device starts `unknown` and moves to `tracked` on the
first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Prepares the control lines and clears the shift register when `clr` is named.

It sets every named line an output in the order `data`, `clk`, `clr`, pulses `clr` if it
is named, and refuses a chip chain with `{error, {invalid_value, chips, Chips}}`. The
shadow starts at `0` with `clr` and `unknown` without it.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{chips := Chips}) when Chips =/= 1 ->
    {error, {invalid_value, chips, Chips}};
init(#{bus := Bus, lines := Lines, pins := Pins, chips := Chips}) ->
    case prepare(Bus, Lines) of
        ok ->
            Shadow =
                case maps:is_key(clr, Lines) of
                    true -> 0;
                    false -> unknown
                end,
            {ok, #{bus => Bus, lines => Lines, pins => Pins, chips => Chips, shadow => Shadow}};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the shadow's bits, `unknown` for every pin while the shadow is not known.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]}.
levels(#{pins := Pins, shadow := Shadow}) ->
    gpio_exp_i2c_util:shadow_bits(Pins, Shadow).

-doc """
The same answer `levels/1` gives: the part has no readback, only the shadow.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(State) ->
    levels(State).

-doc """
Answers `output` for every pin: the part's outputs have no per-pin direction.
""".
-spec directions(map()) -> {ok, [input | output]}.
directions(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, output)}.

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
Sets the given pins in the shadow and shifts the whole byte out MSB first.

The byte's bits go bit 7 down to bit 0, with a `clk` pulse after every bit and no latch
pulse, because the part has no latch. A drive on an unknown shadow starts the shadow at
`0` with the driven pins set.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, lines := Lines, shadow := Shadow0} = State) ->
    Base =
        case Shadow0 of
            unknown -> 0;
            _ -> Shadow0
        end,
    Shadow = gpio_exp_driver:fold_pins(Pins, Level, Base),
    Byte = Shadow band 16#FF,
    case gpio_exp_gpio_util:shift_byte(Bus, Lines, data, clk, Byte) of
        ok -> {ok, State#{shadow => Shadow}};
        {error, _} = Error -> Error
    end.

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
%% Sets the directions in role order and pulses clr when it is named.
-spec prepare(gpio_exp_gpio:handle(), map()) -> ok | {error, term()}.
prepare(Bus, Lines) ->
    case gpio_exp_gpio_util:set_outputs(Bus, Lines, [data, clk, clr]) of
        ok -> gpio_exp_gpio_util:pulse_named(Bus, Lines, clr);
        {error, _} = Error -> Error
    end.
