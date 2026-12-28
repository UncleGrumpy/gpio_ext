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

-module(gpio_exp_hc595).

-moduledoc """
The driver of the 74HC595 shift register family: TI SN74HC595 and 74HCT595, and the
TPIC6B595.

The SN74HC595 and 74HCT595 share the same protocol and pinout, with TTL input levels on the
HCT part; the TPIC6B595 has the same control pins SER, SRCK, RCK, SRCLR and G, with
open-drain power drains instead of the push-pull outputs. The TI sheet SCLS041J describes
the family.

## Lines and pins

| Role | Required | Meaning |
|---|---|---|
| `ser` | yes | serial data input |
| `srclk` | yes | shift-register clock, rising edge shifts one stage toward H |
| `rclk` | yes | storage-register clock, rising edge latches all outputs |
| `srclr` | no | active-low shift-register clear |
| `oe` | no | active-low output enable, low enables the outputs |

The lines are driven only through `m:gpio_exp_gpio`. Pin `n` is bit `n` of the shadow;
chip `c` is `n div 8`, chip 0 facing the MCU, and QA is pin 0 of its chip.

## Shift order

SCLS041J defines that the first stage takes SER and the other stages store the data of the
previous stage. Every rising edge of SRCLK moves every stage toward H, so the last bit
sent lands on QA, which is pin 0. The driver therefore shifts each byte MSB first, which
puts pin `n` at bit `n`. A chain shifts chip `chips - 1`'s byte first and chip 0's last,
big-endian over the shadow integer, and one RCLK pulse after the `8 * chips` SRCLK pulses
latches every chip at once.

## Power-on and quirks

The sheet defines no power-on reset, so `init/1` brings the part to a known state: it sets
every named line an output in the order `ser`, `srclk`, `rclk`, `srclr`, `oe`, pulses
`srclr` when it is named, pulses `rclk`, and drives `oe` low when it is named. The shadow
starts at `0` when `srclr` is named and is `unknown` otherwise. A drive on an unknown
shadow starts the shadow at `0` with the driven pins set: the whole byte goes out, so the
bits the caller did not name go out low, and from then on the shadow is known.

`levels/1` answers the shadow's bits only while the outputs are known enabled - `oe`
named, or the first drive of this run happened - and the shadow is known; otherwise every
pin is `unknown`. `driven/1` answers the shadow's bits, `unknown` while the shadow is not
known. The part has no pull hardware, no polarity register and no per-pin direction: the
OE pin is global. `pulls/1`, `polarity/1`, `set_pulls/3`, `set_polarity/3` and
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
Prepares the control lines and brings the shift and storage registers to a known state.

It sets every named line an output in the order `ser`, `srclk`, `rclk`, `srclr`, `oe`,
pulses `srclr` if it is named, pulses `rclk`, and drives `oe` low if it is named. The
shadow starts at `0` with `srclr` and `unknown` without it.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, lines := Lines, pins := Pins, chips := Chips}) ->
    case prepare(Bus, Lines) of
        ok ->
            Shadow =
                case maps:is_key(srclr, Lines) of
                    true -> 0;
                    false -> unknown
                end,
            {ok, #{
                bus => Bus,
                lines => Lines,
                pins => Pins,
                chips => Chips,
                shadow => Shadow,
                driven => false
            }};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the shadow's bits while the outputs are known enabled and the shadow is known,
`unknown` for every pin otherwise.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]}.
levels(#{lines := Lines, pins := Pins, shadow := Shadow} = State) ->
    case maps:is_key(oe, Lines) orelse maps:get(driven, State) of
        true -> bits(Pins, Shadow);
        false -> {ok, lists:duplicate(Pins, unknown)}
    end.

-doc """
Answers the shadow's bits, `unknown` for every pin while the shadow is not known.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(#{pins := Pins, shadow := Shadow}) ->
    bits(Pins, Shadow).

-doc """
Answers `output` for every pin: the part's outputs have no per-pin direction, only the
global OE pin.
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
Sets the given pins in the shadow and shifts the whole shadow out, MSB first.

Every chip's byte is sent from the far end of the chain down to chip 0, each byte bit 7
to bit 0 with an SRCLK pulse after every bit, and one RCLK pulse latches the whole chain.
A drive on an unknown shadow starts the shadow at `0` with the driven pins set.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, lines := Lines, chips := Chips, shadow := Shadow0} = State) ->
    Base =
        case Shadow0 of
            unknown -> 0;
            _ -> Shadow0
        end,
    Shadow = gpio_exp_driver:fold_pins(Pins, Level, Base),
    case send_all(Bus, Lines, Chips, Shadow) of
        ok -> {ok, State#{shadow => Shadow, driven => true}};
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
%% Brings the lines and registers to the init state: directions first, then clear, latch
%% and enable.
-spec prepare(gpio_exp_gpio:handle(), map()) -> ok | {error, term()}.
prepare(Bus, Lines) ->
    case set_outputs(Bus, Lines, [ser, srclk, rclk, srclr, oe]) of
        ok ->
            case pulse_named(Bus, Lines, srclr) of
                ok ->
                    case pulse_named(Bus, Lines, rclk) of
                        ok -> enable_named(Bus, Lines, oe);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
%% Sets every named role of `Roles` to output, in the order given.
-spec set_outputs(gpio_exp_gpio:handle(), map(), [atom()]) -> ok | {error, term()}.
set_outputs(_Bus, _Lines, []) ->
    ok;
set_outputs(Bus, Lines, [Role | Rest]) ->
    case maps:find(Role, Lines) of
        {ok, Line} ->
            case gpio_exp_gpio:set_direction(Bus, Line, output) of
                ok -> set_outputs(Bus, Lines, Rest);
                {error, _} = Error -> Error
            end;
        error ->
            set_outputs(Bus, Lines, Rest)
    end.

%% @private
%% Pulses `Role` when the line is named, does nothing when it is absent.
-spec pulse_named(gpio_exp_gpio:handle(), map(), atom()) -> ok | {error, term()}.
pulse_named(Bus, Lines, Role) ->
    case maps:find(Role, Lines) of
        {ok, Line} -> pulse(Bus, Line);
        error -> ok
    end.

%% @private
%% Drives `Role` low when the line is named, does nothing when it is absent.
-spec enable_named(gpio_exp_gpio:handle(), map(), atom()) -> ok | {error, term()}.
enable_named(Bus, Lines, Role) ->
    case maps:find(Role, Lines) of
        {ok, Line} -> gpio_exp_gpio:set_level(Bus, Line, 0);
        error -> ok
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
%% Sends every chip's byte from the far end down to chip 0, then pulses RCLK once.
-spec send_all(gpio_exp_gpio:handle(), map(), pos_integer(), non_neg_integer()) ->
    ok | {error, term()}.
send_all(Bus, Lines, Chips, Shadow) ->
    case send_chips(Bus, Lines, Chips - 1, Shadow) of
        ok -> pulse(Bus, maps:get(rclk, Lines));
        {error, _} = Error -> Error
    end.

%% @private
%% Sends the byte of each chip, starting at `ByteIndex` and counting down to 0.
-spec send_chips(gpio_exp_gpio:handle(), map(), integer(), non_neg_integer()) ->
    ok | {error, term()}.
send_chips(_Bus, _Lines, ByteIndex, _Shadow) when ByteIndex < 0 ->
    ok;
send_chips(Bus, Lines, ByteIndex, Shadow) ->
    Byte = (Shadow bsr (8 * ByteIndex)) band 16#FF,
    case send_byte(Bus, Lines, Byte, 7) of
        ok -> send_chips(Bus, Lines, ByteIndex - 1, Shadow);
        {error, _} = Error -> Error
    end.

%% @private
%% Sends one byte bit `Bit` down to 0, writing SER and pulsing SRCLK per bit.
-spec send_byte(gpio_exp_gpio:handle(), map(), byte(), integer()) -> ok | {error, term()}.
send_byte(_Bus, _Lines, _Byte, Bit) when Bit < 0 ->
    ok;
send_byte(Bus, Lines, Byte, Bit) ->
    Value = (Byte bsr Bit) band 1,
    case gpio_exp_gpio:set_level(Bus, maps:get(ser, Lines), Value) of
        ok ->
            case pulse(Bus, maps:get(srclk, Lines)) of
                ok -> send_byte(Bus, Lines, Byte, Bit - 1);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
%% The shadow as a list of pin levels, pin 0 first, or all unknown when the shadow is.
-spec bits(non_neg_integer(), integer() | unknown) -> {ok, [0 | 1 | unknown]}.
bits(Pins, unknown) ->
    {ok, lists:duplicate(Pins, unknown)};
bits(Pins, Shadow) ->
    {ok, [bit_of(Pin, Shadow) || Pin <- lists:seq(0, Pins - 1)]}.

%% @private
%% One bit of the shadow as 0 or 1.
-spec bit_of(non_neg_integer(), integer()) -> 0 | 1.
bit_of(Pin, Shadow) ->
    case Shadow band (1 bsl Pin) of
        0 -> 0;
        _ -> 1
    end.
