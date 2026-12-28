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

-module(gpio_exp_hc40xx).

-moduledoc """
The driver of the 74HC4051 and 74HC4067 analog multiplexers: eight and sixteen channels
selected by a binary address on GPIO lines.

Pins are channels: `hc4051` has 8, `hc4067` 16, and pin n is channel n. The select lines
are `s0` to `s2` (or `s3`), `s0` the least significant select, the enable line is `enable`
and the common line is `common`. The onsemi MC74HC4051A/D datasheet states that "the
binary number on C B A (A is the least significant)" selects one of X0..X7, and that
"When the Enable pin is HIGH, all analog switches are turned off"; the 16-channel select
map is the MC14067B truth table, and the TI SCHS20D datasheet, with A the least
significant bit, D the most significant and a high inhibit selecting none. On
truth-table compatibility the driver
also serves the CD74HC4051 and CD74HC4067, their HCT variants and the 4000-family
equivalents MC14051B, MC14067B and HEF4067B.

The common line, driven and read as a digital GPIO: a channel level is `0` or `1`
whatever voltage the channel carries. Analog reads through the multiplexer need
`esp_adc`, which is not supported yet and may be added later. The `common` line must be
an output-capable MCU line to drive through: on the ESP32, GPIO 34 to 39 are input only.
Reading the levels of the multiplexer runs the whole cycle
of channels from 0 to the last, selecting each one and reading `common` once, so a read
costs the same as reading one pin, and the channel selected last stays connected
afterwards. A floating channel reads whatever the common line holds; the library cannot
mark a channel as floating.

The 74HC4051 and 74HC4067 are bilateral switches: every channel and the common line are
both input and output. The MCU drives `common`, the selected channel carries it, and one
channel connects to `common` at a time, so a drive is one pin per drive: `drive/3` and
`set_directions/3` take exactly one channel pin, and any other shape - an empty list,
several pins, a pin out of range or not an integer - answers `{error, unsupported}`
without touching a line. While a drive is on, `levels/1` and `driven/1` answer the driven
shadow with `unknown` on the disconnected channels and make no gpio call, and
`directions/1` answers `output` at the driven channel and `input` elsewhere. A drive ends
with `set_direction(Name, Pin, input)`, which makes `common` an input again and forgets
the level. There is no pull configuration and no polarity register. The select
lines must not float, the HC input rule, so `init/1` drives them low and holds `enable`
low, which connects channel 0 at the start.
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
The multiplexer answers no reads of its own: the device state machine starts `unknown`
and moves to `tracked` on the first successful drive.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Prepares the select and enable lines as outputs, the common line as an input, drives the
selects and `enable` low, and starts with channel 0 selected.

The selects and `enable` are made outputs in the order `s0`, `s1`, `s2`, `s3`, `enable`
for the roles the configuration names, then `common` is made an input; every select is
driven low, and `enable` is held low. A floating select is prohibited by the HC input
rule, so the channel is 0 and connected from the start.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Handle, lines := Lines, pins := Pins, chips := Chips}) ->
    Selects = select_roles(Lines),
    Outputs = [maps:get(Role, Lines) || Role <- output_roles(Lines)],
    case set_line_directions(Handle, Outputs, output) of
        ok ->
            case gpio_exp_gpio:set_direction(Handle, maps:get(common, Lines), input) of
                ok ->
                    case drive_selects(Handle, Lines, Selects, 0) of
                        ok ->
                            case gpio_exp_gpio:set_level(Handle, maps:get(enable, Lines), 0) of
                                ok ->
                                    {ok, #{
                                        bus => Handle,
                                        lines => Lines,
                                        pins => Pins,
                                        chips => Chips,
                                        common => input,
                                        channel => 0
                                    }};
                                {error, _} = Error ->
                                    Error
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the channel levels: the driven shadow while a drive is on, the read cycle of every
channel otherwise.

The cycle matters for the cost: one read of the multiplexer or one read of a single pin
runs the whole cycle of channels 0 to the last, one `read/2` of `common` per channel,
and the last channel stays selected afterwards. A channel whose common line is floating
reads `0` or `1` as the line holds it; the library cannot mark it as floating. While a
drive is on, the answer is the state's level at the driven channel and `unknown` on the
disconnected channels, with no gpio call: a read would need `common` as an input and
would end the drive.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
levels(#{bus := Bus, lines := Lines, pins := Pins, common := Common, channel := Channel} = State) ->
    case Common =:= output of
        true ->
            Level = maps:get(level, State, unknown),
            {ok, [
                case Pin of
                    Channel -> Level;
                    _ -> unknown
                end
             || Pin <- lists:seq(0, Pins - 1)
            ]};
        false ->
            read_channels(0, Pins, Bus, Lines, [])
    end.

-doc """
Answers the driven shadow: the level of the channel a drive carries and `unknown` on the
disconnected channels, or `unknown` for every channel before the first drive.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(#{pins := Pins, common := Common, channel := Channel} = State) ->
    case Common =:= output of
        true ->
            Level = maps:get(level, State, unknown),
            {ok, [
                case Pin of
                    Channel -> Level;
                    _ -> unknown
                end
             || Pin <- lists:seq(0, Pins - 1)
            ]};
        false ->
            {ok, lists:duplicate(Pins, unknown)}
    end.

-doc """
Answers the directions: while a drive is on, `output` at the driven channel and `input`
elsewhere - the common line is the one output - and `input` for every channel otherwise.
""".
-spec directions(map()) -> {ok, [input | output]}.
directions(#{pins := Pins, common := Common, channel := Channel}) ->
    case Common =:= output of
        true ->
            {ok, [
                case Pin of
                    Channel -> output;
                    _ -> input
                end
             || Pin <- lists:seq(0, Pins - 1)
            ]};
        false ->
            {ok, lists:duplicate(Pins, input)}
    end.

-doc """
Answers `{error, unsupported}`: the multiplexer has no pull resistors.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the multiplexer has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Drives one channel: selects it, puts the level on the common line and makes `common` an
output.

The order is the safe one: the select bits and the low `enable` first, so the level
cannot reach the previously selected channel, then the level on `common` - which the
`gpio` module accepts while `common` is still an input, writing the output latch only -
and then `common` made an output. Any other shape - an empty list, several pins, a pin
out of range or not an integer - answers `{error, unsupported}` without touching a line,
one channel connecting to `common` at a time.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive([Pin], Level, #{bus := Bus, lines := Lines, pins := Pins, common := Common} = State) when
    is_integer(Pin), Pin >= 0, Pin < Pins, Level =:= 0 orelse Level =:= 1
->
    case select(Pin, Bus, Lines) of
        ok ->
            CommonLine = maps:get(common, Lines),
            case gpio_exp_gpio:set_level(Bus, CommonLine, Level) of
                ok ->
                    case Common =:= output of
                        true ->
                            {ok, State#{common => output, level => Level, channel => Pin}};
                        false ->
                            case gpio_exp_gpio:set_direction(Bus, CommonLine, output) of
                                ok ->
                                    {ok, State#{common => output, level => Level, channel => Pin}};
                                {error, _} = Error ->
                                    Error
                            end
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
drive(_Pins, _Level, _State) ->
    {error, unsupported}.

-doc """
Makes one channel's direction: selecting it and driving it is the same sequence a drive
makes, so `set_directions([Pin], output, State)` selects the pin, puts the remembered
level on `common` - `0` where no drive has run - and makes `common` an output.

`set_directions([Pin], input, State)` ends a drive: `common` is made an input again and
the level is forgotten, while the channel stays selected. A state that already has
`common` as an input is answered unchanged, with no gpio call. Any other shape - an
empty list, several pins, a pin out of range - answers `{error, unsupported}` without
touching a line.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {ok, map()} | {error, term()}.
set_directions(
    [Pin], output, #{bus := Bus, lines := Lines, pins := Pins, common := Common} = State
) when
    is_integer(Pin), Pin >= 0, Pin < Pins
->
    Level = maps:get(level, State, 0),
    case select(Pin, Bus, Lines) of
        ok ->
            CommonLine = maps:get(common, Lines),
            case gpio_exp_gpio:set_level(Bus, CommonLine, Level) of
                ok ->
                    case Common =:= output of
                        true ->
                            {ok, State#{common => output, level => Level, channel => Pin}};
                        false ->
                            case gpio_exp_gpio:set_direction(Bus, CommonLine, output) of
                                ok ->
                                    {ok, State#{common => output, level => Level, channel => Pin}};
                                {error, _} = Error ->
                                    Error
                            end
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
set_directions(
    [Pin], input, #{bus := Bus, lines := Lines, pins := Pins, common := Common} = State
) when
    is_integer(Pin), Pin >= 0, Pin < Pins
->
    case Common =:= input of
        true ->
            {ok, State};
        false ->
            case gpio_exp_gpio:set_direction(Bus, maps:get(common, Lines), input) of
                ok -> {ok, maps:remove(level, State#{common => input})};
                {error, _} = Error -> Error
            end
    end;
set_directions(_Pins, _Direction, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the multiplexer has no pull resistors.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the multiplexer has no polarity register.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) -> {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% Selects channel `Channel`: drives every select bit and keeps `enable` low. The
%% channel stays connected after a read.
-spec select(non_neg_integer(), gpio_exp_gpio:handle(), map()) -> ok | {error, term()}.
select(Channel, Bus, Lines) ->
    case drive_selects(Bus, Lines, select_roles(Lines), Channel) of
        ok -> gpio_exp_gpio:set_level(Bus, maps:get(enable, Lines), 0);
        {error, _} = Error -> Error
    end.

%% Reads the common line once per channel, from channel 0 to `Pins` - 1: one select
%% group per channel, and the last channel stays selected afterwards.
-spec read_channels(
    non_neg_integer(),
    non_neg_integer(),
    gpio_exp_gpio:handle(),
    map(),
    [0 | 1]
) -> {ok, [0 | 1]} | {error, term()}.
read_channels(Pins, Pins, _Bus, _Lines, Acc) ->
    {ok, lists:reverse(Acc)};
read_channels(Channel, Pins, Bus, Lines, Acc) ->
    case select(Channel, Bus, Lines) of
        ok ->
            case gpio_exp_gpio:read(Bus, maps:get(common, Lines)) of
                {ok, Level} ->
                    read_channels(Channel + 1, Pins, Bus, Lines, [Level | Acc]);
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

%% The select roles present in `Lines`, in the fixed order s0 to s3.
-spec select_roles(map()) -> [atom()].
select_roles(Lines) ->
    [Role || Role <- [s0, s1, s2, s3], maps:is_key(Role, Lines)].

%% The roles made outputs at start, in the fixed order s0 to s3, then enable.
-spec output_roles(map()) -> [atom()].
output_roles(Lines) ->
    [Role || Role <- [s0, s1, s2, s3, enable], maps:is_key(Role, Lines)].

%% Sets the direction of each line of `Lines` in order; stops at the first error.
-spec set_line_directions(gpio_exp_gpio:handle(), [term()], input | output) ->
    ok | {error, term()}.
set_line_directions(_Handle, [], _Direction) ->
    ok;
set_line_directions(Handle, [Line | Rest], Direction) ->
    case gpio_exp_gpio:set_direction(Handle, Line, Direction) of
        ok -> set_line_directions(Handle, Rest, Direction);
        {error, _} = Error -> Error
    end.

%% Drives every select line to the bit of `Channel` at its position, lowest first.
-spec drive_selects(gpio_exp_gpio:handle(), map(), [atom()], non_neg_integer()) ->
    ok | {error, term()}.
drive_selects(Handle, Lines, Roles, Channel) ->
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
