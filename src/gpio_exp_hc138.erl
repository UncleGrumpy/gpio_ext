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

-module(gpio_exp_hc138).

-moduledoc """
The driver of the 74HC138 3-to-8 line decoder: eight outputs Y0..Y7 of which exactly one
is low at a time, selected by three address lines.

Pins are the decoder's outputs Y0 to Y7; pin n is output Yn. The address lines are `a`,
`b` and `c`, with `a` the least significant bit, the datasheet's A, B and C. The enable
pins are the board's business - tied for always-on use - and are not configurable. The
decoder is the smallest extension of the driver behaviour: `drive/3` of exactly one pin
at level `0` selects that channel by putting the pin's three bits on the address lines,
and every other drive shape answers `{error, unsupported}`, because the chip cannot make
one output high alone nor two outputs low together. `write(Name, N, low)` selects N: N
is the one low output and the other seven are high, and writing another pin low raises N
- the chip has no per-pin latch, the address lines pick the one low output. Raising N
without lowering another pin needs an enable line, and the library does not configure
the enable pins. `write/2` answers `{error, unsupported}` before anything is written.

The levels are combinational: the selected pin is `0` and every other pin `1`, with no
readback, and the shadow is the truth. A 74HC138 also scans keyboard matrices, where the
three address lines pick one of eight rows or columns to pull low; the lines are
whatever the configuration names.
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
The decoder answers no reads: the device state machine starts `unknown` and moves to
`tracked` on the first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Makes the address lines outputs, drives all three low, and starts with channel 0
selected: pin 0 is low and pins 1 to 7 are high from the start.

The address lines are made outputs in the order `a`, `b`, `c` and driven low in the
same order, so the floating-address power-on state ends deterministically.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Handle, lines := Lines, pins := Pins, chips := Chips}) ->
    Roles = address_roles(Lines),
    AddressLines = [maps:get(Role, Lines) || Role <- Roles],
    case set_line_directions(Handle, AddressLines, output) of
        ok ->
            case drive_address(Handle, Lines, Roles, 0) of
                ok ->
                    {ok, #{
                        bus => Handle,
                        lines => Lines,
                        pins => Pins,
                        chips => Chips,
                        channel => 0
                    }};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the combinational levels from the shadow: the selected pin is `0` and every
other pin `1`.
""".
-spec levels(map()) -> {ok, [0 | 1]}.
levels(#{pins := Pins, channel := Channel}) ->
    {ok, [channel_level(Pin, Channel) || Pin <- lists:seq(0, Pins - 1)]}.

-doc """
The same answer `levels/1` gives: combinational, no readback, the shadow is the truth.
""".
-spec driven(map()) -> {ok, [0 | 1]}.
driven(State) ->
    levels(State).

-doc """
Answers `output` for every pin: the pins are the decoder's outputs Y0 to Y7.
""".
-spec directions(map()) -> {ok, [output]}.
directions(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, output)}.

-doc """
Answers `{error, unsupported}`: the decoder has no pull resistors.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the decoder has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Drives the three address lines to the bits of the one pin of `Pins` when `Level` is `0`,
which selects that output low.

Every other drive shape answers `{error, unsupported}` without touching a GPIO line: a
level of `1`, an empty list, several pins, or a pin beyond the decoder's outputs. The
chip cannot make one output high alone, nor two outputs low together.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive([Pin], 0, #{bus := Bus, lines := Lines, pins := Pins} = State) when
    is_integer(Pin), Pin >= 0, Pin < Pins
->
    Roles = address_roles(Lines),
    case drive_address(Bus, Lines, Roles, Pin) of
        ok -> {ok, State#{channel => Pin}};
        {error, _} = Error -> Error
    end;
drive(_Pins, _Level, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the decoder has no direction registers.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {error, unsupported}.
set_directions(_Pins, _Direction, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the decoder has no pull resistors.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the decoder has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) -> {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% The level of one pin: low for the selected channel, high for every other pin.
-spec channel_level(non_neg_integer(), non_neg_integer()) -> 0 | 1.
channel_level(Channel, Channel) ->
    0;
channel_level(_Pin, _Channel) ->
    1.

%% The address roles present in `Lines`, in the fixed order a, b, c.
-spec address_roles(map()) -> [atom()].
address_roles(Lines) ->
    [Role || Role <- [a, b, c], maps:is_key(Role, Lines)].

%% Sets the direction of each address line in order; stops at the first error.
-spec set_line_directions(gpio_exp_gpio:handle(), [term()], input | output) ->
    ok | {error, term()}.
set_line_directions(_Handle, [], _Direction) ->
    ok;
set_line_directions(Handle, [Line | Rest], Direction) ->
    case gpio_exp_gpio:set_direction(Handle, Line, Direction) of
        ok -> set_line_directions(Handle, Rest, Direction);
        {error, _} = Error -> Error
    end.

%% Drives the address lines to the bits of `Channel`, a least significant first.
-spec drive_address(gpio_exp_gpio:handle(), map(), [atom()], non_neg_integer()) ->
    ok | {error, term()}.
drive_address(Handle, Lines, Roles, Channel) ->
    drive_bits(Handle, Lines, Roles, Channel, 0).

-spec drive_bits(gpio_exp_gpio:handle(), map(), [atom()], non_neg_integer(), non_neg_integer()) ->
    ok | {error, term()}.
drive_bits(_Handle, _Lines, [], _Channel, _Bit) ->
    ok;
drive_bits(Handle, Lines, [Role | Rest], Channel, Bit) ->
    Level = (Channel bsr Bit) band 1,
    case gpio_exp_gpio:set_level(Handle, maps:get(Role, Lines), Level) of
        ok -> drive_bits(Handle, Lines, Rest, Channel, Bit + 1);
        {error, _} = Error -> Error
    end.
