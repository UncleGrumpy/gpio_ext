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

-module(gpio_exp_boards).

-moduledoc """
The pin function maps of the boards `gpio_exp` knows.

A board's map goes from each expander on the board to the functions of its pins, each pin naming
what it does on that board. The maps are in `include/pin_function_map.hrl`, one macro per board,
with the source of every board's facts beside it. Three boards have a map: `tab5`,
`tlora_pager` and `waveshare_s3_cam`. The `custom` board answers the map of the
`PIN_FUNCTIONS_CUSTOM` macro of the same header, empty until a custom map is put there.
""".
-export([boards/0, map/1]).
-export_type([board/0, pin_function_map/0]).

-include("pin_function_map.hrl").

-doc """
A board whose pin functions `gpio_exp` knows.

One of the boards `boards/0` lists.
""".
-type board() :: atom().

-doc """
The pin functions of the expanders of a board.

A map from expander identity to the functions of its pins. An I2C expander is identified by its
`ic` atom and the 7-bit address it answers at, `{IC, Address}`; a GPIO-driven expander by its
`name` atom. A pin map goes from pin number to the atom naming what the pin does on the board;
`none` marks a pin wired to nothing, and a pin no entry names is absent.
""".
-type pin_function_map() :: #{{atom(), 0..127} | atom() => #{non_neg_integer() => atom()}}.

-doc """
The boards whose pin functions `gpio_exp` knows, sorted.

Each is a valid board for `map/1`.
""".
-spec boards() -> [board()].
boards() ->
    [tab5, tlora_pager, waveshare_s3_cam].

-doc """
The pin function map of a board.

One of the boards `boards/0` lists, or `custom` for the map of the
`PIN_FUNCTIONS_CUSTOM` macro. Any other atom answers
`{error, {unknown_board, Board}}`.
""".
-spec map(Board :: board()) -> {ok, pin_function_map()} | {error, {unknown_board, atom()}}.
map(tab5) ->
    {ok, board_map(tab5)};
map(tlora_pager) ->
    {ok, board_map(tlora_pager)};
map(waveshare_s3_cam) ->
    {ok, board_map(waveshare_s3_cam)};
map(custom) ->
    {ok, board_map(custom)};
map(Board) ->
    {error, {unknown_board, Board}}.

%% The map of one board, one clause per board; each clause names its macro so the atoms
%% of the maps stay in the beam.
-spec board_map(Board :: board()) -> pin_function_map().
board_map(tab5) -> ?PIN_FUNCTIONS_TAB5;
board_map(tlora_pager) -> ?PIN_FUNCTIONS_TLORA_PAGER;
board_map(waveshare_s3_cam) -> ?PIN_FUNCTIONS_WAVESHARE_S3_CAM;
board_map(custom) -> ?PIN_FUNCTIONS_CUSTOM.
