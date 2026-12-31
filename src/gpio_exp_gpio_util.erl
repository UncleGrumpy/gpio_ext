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

-module(gpio_exp_gpio_util).

-moduledoc """
Internal helpers shared by the GPIO-driven IO expander drivers.

Line direction setting, pulses, shift-register bit shifting and select-line driving
that the shift registers, the multiplexers and the decoder perform in the same way
live here.
""".
-export([
    drive_bits/4,
    pulse/2,
    pulse_named/3,
    set_line_directions/3,
    set_outputs/3,
    shift_byte/5
]).

-doc """
Drives the lines named by `Roles` to the bits of `Channel`, least significant bit
first, and stops at the first error.
""".
-spec drive_bits(gpio_exp_gpio:handle(), map(), [atom()], non_neg_integer()) ->
    ok | {error, term()}.
drive_bits(Handle, Lines, Roles, Channel) ->
    drive_bits(Handle, Lines, Roles, Channel, 0).

-doc """
A pulse of `Line`: low then high, a rising edge with no prior state assumed.
""".
-spec pulse(gpio_exp_gpio:handle(), gpio_exp_gpio:line()) -> ok | {error, term()}.
pulse(Bus, Line) ->
    case gpio_exp_gpio:set_level(Bus, Line, 0) of
        ok -> gpio_exp_gpio:set_level(Bus, Line, 1);
        {error, _} = Error -> Error
    end.

-doc """
Pulses `Role` when the line is named in `Lines`, does nothing when it is absent.
""".
-spec pulse_named(gpio_exp_gpio:handle(), map(), atom()) -> ok | {error, term()}.
pulse_named(Bus, Lines, Role) ->
    case maps:find(Role, Lines) of
        {ok, Line} -> pulse(Bus, Line);
        error -> ok
    end.

-doc """
Sets the direction of each line of `Lines` in order; stops at the first error.
""".
-spec set_line_directions(gpio_exp_gpio:handle(), [term()], input | output) ->
    ok | {error, term()}.
set_line_directions(_Handle, [], _Direction) ->
    ok;
set_line_directions(Handle, [Line | Rest], Direction) ->
    case gpio_exp_gpio:set_direction(Handle, Line, Direction) of
        ok -> set_line_directions(Handle, Rest, Direction);
        {error, _} = Error -> Error
    end.

-doc """
Sets every role of `Roles` that is named in `Lines` to output, in the order given;
stops at the first error.
""".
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

-doc """
Shifts one byte out bit 7 down to bit 0, writing `DataRole` and pulsing `ClockRole`
for each bit.
""".
-spec shift_byte(gpio_exp_gpio:handle(), map(), atom(), atom(), byte()) ->
    ok | {error, term()}.
shift_byte(Bus, Lines, DataRole, ClockRole, Byte) ->
    shift_bit(Bus, Lines, DataRole, ClockRole, Byte, 7).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
-spec drive_bits(
    gpio_exp_gpio:handle(), map(), [atom()], non_neg_integer(), non_neg_integer()
) ->
    ok | {error, term()}.
drive_bits(_Handle, _Lines, [], _Channel, _Bit) ->
    ok;
drive_bits(Handle, Lines, [Role | Rest], Channel, Bit) ->
    Level = (Channel bsr Bit) band 1,
    case gpio_exp_gpio:set_level(Handle, maps:get(Role, Lines), Level) of
        ok -> drive_bits(Handle, Lines, Rest, Channel, Bit + 1);
        {error, _} = Error -> Error
    end.

%% @private
-spec shift_bit(
    gpio_exp_gpio:handle(), map(), atom(), atom(), byte(), integer()
) -> ok | {error, term()}.
shift_bit(_Bus, _Lines, _DataRole, _ClockRole, _Byte, Bit) when Bit < 0 ->
    ok;
shift_bit(Bus, Lines, DataRole, ClockRole, Byte, Bit) ->
    Value = (Byte bsr Bit) band 1,
    case gpio_exp_gpio:set_level(Bus, maps:get(DataRole, Lines), Value) of
        ok ->
            case pulse(Bus, maps:get(ClockRole, Lines)) of
                ok -> shift_bit(Bus, Lines, DataRole, ClockRole, Byte, Bit - 1);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.
