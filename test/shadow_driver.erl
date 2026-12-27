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
%% cannot be read back: one write-only direction register at 16#02 and one
%% write-only output register at 16#03, the shape of the Waveshare CH32V003
%% firmware. The driven levels live in the shadow this driver keeps, and every pin
%% answers `unknown` until the first drive of this run has succeeded.
-module(shadow_driver).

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
The IC of this double cannot be read back: the device state machine starts `unknown`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Makes all pins outputs with one write to the direction register, and keeps the
shadow unknown: the levels of this run are known only after the first drive.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins, initial := Initial}) ->
    case gpio_exp_i2c:write_reg(Bus, Address, 16#02, 16#FF) of
        ok -> {ok, #{bus => Bus, address => Address, pins => Pins, initial => Initial}};
        {error, _} = Error -> Error
    end.

-doc """
Answers the shadow once the first drive succeeded, `unknown` for every pin before.
""".
-spec levels(map()) -> {ok, [0 | 1 | unknown]}.
levels(#{pins := Pins, out := Out}) when is_integer(Out) ->
    {ok, [bit(Bit, Out) || Bit <- lists:seq(0, Pins - 1)]};
levels(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, unknown)}.

-doc """
The same answer `levels/1` gives: the shadow is all this IC can know.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]}.
driven(State) ->
    levels(State).

-doc """
Answers `output` for every pin: `init/1` wrote the direction register.
""".
-spec directions(map()) -> {ok, [output]}.
directions(#{pins := Pins}) ->
    {ok, lists:duplicate(Pins, output)}.

-doc """
Answers `{error, unsupported}`.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`.
""".
-spec polarity(map()) -> {error, unsupported}.
polarity(_State) ->
    {error, unsupported}.

-doc """
Changes the shadow and writes the whole output register from it. The first drive
bases the shadow on `initial`.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, #{bus := Bus, address := Address, initial := Initial} = State) ->
    Out0 =
        case maps:find(out, State) of
            {ok, Known} when is_integer(Known) -> Known;
            error -> Initial
        end,
    Out = fold_pins(Pins, Level, Out0),
    case gpio_exp_i2c:write_reg(Bus, Address, 16#03, Out) of
        ok -> {ok, State#{out => Out}};
        {error, _} = Error -> Error
    end.

-doc """
Answers `ok` without touching anything: the double's IC has one direction for all
pins, written by `init/1`.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {ok, map()}.
set_directions(_Pins, _Direction, State) ->
    {ok, State}.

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
-spec bit(non_neg_integer(), byte()) -> 0 | 1.
bit(Bit, Byte) ->
    case Byte band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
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
