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

%% A driver double for the device tests, recording the environment the device
%% starts it with and answering it back from a `levels` call. A `bus` of the
%% atom `unavailable` makes `init/1` refuse to start, so a test can exercise a
%% device whose driver never started.
-module(functions_driver).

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
The IC of this double cannot be read back: the device state machine starts
`unknown`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    false.

-doc """
Remembers the environment it was started with. With a `bus` of `unavailable` the
driver refuses to start, as an absent device does.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := unavailable}) ->
    {error, unavailable};
init(Env) ->
    {ok, #{env => Env}}.

-doc """
Answers the environment the driver was started with.
""".
-spec levels(map()) -> {ok, map()}.
levels(#{env := Env}) ->
    {ok, #{env => Env}}.

-doc """
The same answer `levels/1` gives.
""".
-spec driven(map()) -> {ok, map()}.
driven(State) ->
    levels(State).

-doc """
Answers `{error, unsupported}`.
""".
-spec directions(map()) -> {error, unsupported}.
directions(_State) ->
    {error, unsupported}.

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
Answers `{error, unsupported}`.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {error, unsupported}.
drive(_Pins, _Level, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`.
""".
-spec set_directions([non_neg_integer()], input | output, map()) -> {error, unsupported}.
set_directions(_Pins, _Direction, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Answers `{error, unsupported}`.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) -> {error, unsupported}.
set_polarity(_Pins, _P, _State) ->
    {error, unsupported}.
