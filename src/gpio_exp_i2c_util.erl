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

-module(gpio_exp_i2c_util).

-moduledoc """
Internal helpers shared by the I2C IO expander drivers.

Bit extraction, register read-modify-write operations, two-port dispatch and shadow
bit helpers that several I2C drivers perform in the same way live here. Helpers whose
meaning depends on a family's register polarity stay in the driver that owns that
family.
""".
-export([
    bit_of/2,
    bit_of/3,
    dir_of/3,
    driven_of/3,
    driven_of/5,
    per_port/3,
    pol_of/2,
    pol_of/3,
    read_pair/3,
    read_two/4,
    rmw/5,
    shadow_bits/2,
    split_ports/1
]).

-doc """
Bit `Bit` of the one-byte register `Byte`, as 0 or 1.
""".
-spec bit_of(non_neg_integer(), byte()) -> 0 | 1.
bit_of(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.

-doc """
Bit `Bit` of the two one-byte registers `Low` and `High`: bits 0 to 7 are in `Low`,
bits 8 and above in `High`.
""".
-spec bit_of(non_neg_integer(), byte(), byte()) -> 0 | 1.
bit_of(Bit, Low, _High) when Bit < 8 ->
    bit_of(Bit, Low);
bit_of(Bit, _Low, High) ->
    bit_of(Bit - 8, High).

-doc """
The direction of one pin when the direction bitmap sets 0 for output and 1 for
input: `LowDir` holds pins 0 to 7, `HighDir` pins 8 and above.
""".
-spec dir_of(non_neg_integer(), byte(), byte()) -> input | output.
dir_of(Bit, LowDir, HighDir) ->
    case bit_of(Bit, LowDir, HighDir) of
        0 -> output;
        1 -> input
    end.

-doc """
The driven level of one pin when the direction register sets 0 for output and 1 for
input: the latch bit when the pin is an output, else `unknown`.
""".
-spec driven_of(non_neg_integer(), byte(), byte()) -> 0 | 1 | unknown.
driven_of(Bit, Out, Dir) ->
    driven_of(Bit, Out, 0, Dir, 0).

-doc """
The driven level of one pin of a two-port part when the direction registers set 0 for
output and 1 for input: the latch bit when the pin is an output, else `unknown`.
""".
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

-doc """
Runs `Fun(Port, Pins, Extra)` once per port the pins of `Pins` touch, port 0 first,
and fails at the first error.
""".
-spec per_port([non_neg_integer()], fun((0 | 1, [non_neg_integer()], [term()]) -> term()), [
    term()
]) ->
    ok | {error, term()}.
per_port(Pins, Fun, Extra) ->
    {Low, High} = split_ports(Pins),
    case run_port(0, Low, Fun, Extra) of
        ok -> run_port(1, High, Fun, Extra);
        {error, _} = Error -> Error
    end.

-doc """
The polarity of one pin: `normal` when its polarity bit is 0, `inverted` when it is
1.
""".
-spec pol_of(non_neg_integer(), byte()) -> normal | inverted.
pol_of(Bit, Byte) ->
    case bit_of(Bit, Byte) of
        0 -> normal;
        1 -> inverted
    end.

-doc """
The polarity of one pin of a two-port part: `normal` when its polarity bit is 0,
`inverted` when it is 1.
""".
-spec pol_of(non_neg_integer(), byte(), byte()) -> normal | inverted.
pol_of(Bit, Low, High) ->
    case bit_of(Bit, Low, High) of
        0 -> normal;
        1 -> inverted
    end.

-doc """
Reads two consecutive one-byte registers as one two-byte transfer, lowest register
first: returns `{ok, Low, High}`.
""".
-spec read_pair(gpio_exp_i2c:bus(), byte(), byte()) ->
    {ok, byte(), byte()} | {error, term()}.
read_pair(Bus, Address, Register) ->
    case gpio_exp_i2c:read_regs(Bus, Address, Register, 2) of
        {ok, <<Low, High>>} -> {ok, Low, High};
        {error, _} = Error -> Error
    end.

-doc """
Reads two one-byte registers with two separate reads, the first register's answer
first: returns `{ok, First, Second}`.
""".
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

-doc """
Read-modify-writes one register: reads it, changes the pins' bits to `Value` and
writes it back.
""".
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

-doc """
The output shadow as a list of pin levels, pin 0 first, or all `unknown` when the
shadow is `unknown`.
""".
-spec shadow_bits(non_neg_integer(), integer() | unknown) -> {ok, [0 | 1 | unknown]}.
shadow_bits(Pins, unknown) ->
    {ok, lists:duplicate(Pins, unknown)};
shadow_bits(Pins, Shadow) ->
    {ok, [bit_of(Pin, Shadow) || Pin <- lists:seq(0, Pins - 1)]}.

-doc """
The pins of each port, in pin order: pins 0 to 7 and pins 8 and above with the offset
removed.
""".
-spec split_ports([non_neg_integer()]) -> {[non_neg_integer()], [non_neg_integer()]}.
split_ports(Pins) ->
    {[Pin || Pin <- Pins, Pin < 8], [Pin - 8 || Pin <- Pins, Pin >= 8]}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
-spec run_port(0 | 1, [non_neg_integer()], fun((0 | 1, [non_neg_integer()], [term()]) -> term()), [
    term()
]) ->
    ok | {error, term()}.
run_port(_Port, [], _Fun, _Extra) ->
    ok;
run_port(Port, Pins, Fun, Extra) ->
    Fun(Port, Pins, Extra).
