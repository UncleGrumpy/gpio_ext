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

%% A driver double for the device tests, standing in for an IC whose output state
%% can be read back. `levels/1` reads the register file of the `i2c` stand-in; the
%% driven levels and the directions live in the map the state carries.
-module(tracked_driver).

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
The IC of this double holds its output state: the device state machine starts
`tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of the register file, and remembers the bus,
the address and the pin count. Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, 16#00) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual levels of every pin from the register file, one byte, pin 0 first.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{pins := Pins} = State) ->
    read(State, fun(Byte) -> [bit(Bit, Byte) || Bit <- lists:seq(0, Pins - 1)] end).

-doc """
Answers the driven levels from the map the state carries.
""".
-spec driven(map()) -> {ok, [0 | 1]}.
driven(#{pins := Pins, out := Out}) ->
    {ok, [bit(Bit, Out) || Bit <- lists:seq(0, Pins - 1)]}.

-doc """
Answers the directions from the map the state carries.
""".
-spec directions(map()) -> {ok, [input | output]}.
directions(#{pins := Pins, dir := Dir}) ->
    {ok, [dir_of(Bit, Dir) || Bit <- lists:seq(0, Pins - 1)]}.

-doc """
Answers `{error, unsupported}`: the double's IC has no pulls.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`: the double's IC has no polarity register.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Read-modify-writes the latch byte in the register file and remembers it and the new
directions.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address} = State) ->
    case gpio_exp_i2c:read_reg(Bus, Address, 16#01) of
        {ok, Old} ->
            Out = fold_pins(Pins, Level, Old),
            case gpio_exp_i2c:write_reg(Bus, Address, 16#01, Out) of
                ok ->
                    Dir = fold_pins(Pins, 1, maps:get(dir, State, 0)),
                    {ok, State#{out => Out, dir => Dir}};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Remembers the new directions in the map, touching no register.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {ok, map()}.
set_directions(Pins, Direction, State) ->
    Bit =
        case Direction of
            input -> 0;
            output -> 1
        end,
    {ok, State#{dir := fold_pins(Pins, Bit, maps:get(dir, State, 0))}}.

-doc """
Answers `{error, unsupported}`.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Runs `Fun` on one byte read from register 16#00 of the register file.
-spec read(map(), fun((byte()) -> [term()])) -> {ok, [term()]} | {error, term()}.
read(#{bus := Bus, address := Address}, Fun) ->
    case gpio_exp_i2c:read_reg(Bus, Address, 16#00) of
        {ok, Byte} -> {ok, Fun(Byte)};
        {error, _} = Error -> Error
    end.

%% @private
-spec bit(non_neg_integer(), byte()) -> 0 | 1.
bit(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end.

%% @private
-spec dir_of(non_neg_integer(), byte()) -> input | output.
dir_of(Bit, Dir) ->
    case bit(Bit, Dir) of
        0 -> input;
        1 -> output
    end.

%% @private
%% Sets or clears every pin of `Pins` in `Byte` to `Value`.
-spec fold_pins([non_neg_integer()], 0 | 1, byte()) -> byte().
fold_pins(Pins, Value, Byte) ->
    lists:foldl(
        fun
            (Pin, Acc) when Value =:= 0 -> Acc band bnot (1 bsl Pin);
            (Pin, Acc) -> Acc bor (1 bsl Pin)
        end,
        Byte,
        Pins
    ).
