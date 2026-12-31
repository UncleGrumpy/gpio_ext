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

-module(gpio_exp_gpio).

-moduledoc """
GPIO line access over the AtomVM `gpio` module, for drivers of GPIO-driven IO expanders.

This is the only module of the library that calls the VM's built-in `gpio` module. On all
three AtomVM platforms that have it the module sits behind the same port-based functions:
`open/0` answers a handle (a port on the ESP32 and the STM32, a pid on the RP2), `close/1`
releases it, `read/2` answers `high` or `low`, `set_direction/3` takes `input` or `output`,
and `set_level/3` takes `low` or `high` or `0` or `1`. This module exposes just what the
drivers of this library need: open, close, read, set a direction and set a level. It never
asks for `output_od`, and it passes a level as `0` or `1`.

A line is a non-negative integer or a `{Bank, Pin}` pair: `{a, 0}` to `{k, 15}` on the
STM32, and `{wl, 0}` to `{wl, 2}` for the wireless pins of the RP2. Only the shape is
checked here; a line the platform does not have surfaces as a `gpio` error at first use.

`open/1` takes the parameters of the `gpio` module as a map. The `gpio` module takes none
today, so an empty map is the only accepted value; every key is refused as unknown and a
value that is no map as invalid.

## Errors

Nothing raises out of these functions. Every failure of the transport comes back as
`{error, {gpio_error, Reason}}`, where `Reason` preserves the underlying cause: what the
`gpio` module answered in its `{error, Reason}`, the atom `error` for a bare error answer,
`{gpio_failed, Class, Exception}` when it raised, or `{bad_return, Name, Term}` for a foreign
return. `read/2` answers `{ok, 1}` for `high` and `{ok, 0}` for `low`; the other calls answer
`ok` when the transport succeeded.

| `gpio` answer | Here |
| --- | --- |
| `ok` | `ok` |
| `{error, Reason}` | `{error, {gpio_error, Reason}}` |
| `high`, `low` (from `read/2`) | `{ok, 1}`, `{ok, 0}` |
| `error` | `{error, {gpio_error, error}}` |
| raises `Class:Reason` | `{error, {gpio_error, {gpio_failed, Class, Reason}}}` |
| anything else | `{error, {gpio_error, {bad_return, Name, Term}}}` |

Argument checks made here before the transport is called stay distinct from transport
failures. `open/1` refuses a wrong value with `{error, {invalid_value, gpio, Params}}` or
`{error, {unknown_key, {gpio, Key}}}`, and a line of the wrong shape, a direction other than
`input` or `output` and a level other than `0` or `1` are refused with
`{error, {invalid_value, Key, Value}}` before `gpio` is called.

The `gpio` module exists only on AtomVM. On host Erlang the eunit suite runs the library
against the stand-in `test/gpio.erl`, which has the same exports.
""".
-export([close/1, open/1, read/2, set_direction/3, set_level/3, valid_line/1]).
-export_type([handle/0, line/0]).

-doc """
The handle that `gpio:open/0` returns: a port on the ESP32 and the STM32, a pid on the RP2.
Treat it as opaque.
""".
-type handle() :: term().

-doc """
A GPIO line: a non-negative integer, a `{Bank, Pin}` pair with `Bank` from `a` to `k` and
`Pin` from `0` to `15` on the STM32, or `{wl, Pin}` with `Pin` from `0` to `2` for the
wireless pins of the RP2.
""".
-type line() :: non_neg_integer() | {a | b | c | d | e | f | g | h | i | j | k, 0..15} | {wl, 0..2}.

-doc """
Opens the GPIO device.

`Params` has to be a map, and `gpio:open/0` takes no parameters today, so an empty map is
the only accepted value. A non-map is refused with `{error, {invalid_value, gpio, Params}}`
and any key with `{error, {unknown_key, {gpio, Key}}}`. The `gpio:open/0` call is the
strict form, so the caller owns the handle and has to close it with `close/1`.
""".
-spec open(Params :: map()) -> {ok, handle()} | {error, term()}.
open(Params) when not is_map(Params) ->
    {error, {invalid_value, gpio, Params}};
open(Params) when map_size(Params) > 0 ->
    [Key | _] = maps:keys(Params),
    {error, {unknown_key, {gpio, Key}}};
open(_Params) ->
    opened(safely(fun() -> gpio:open() end)).

-doc """
Closes a handle that `open/1` returned.
""".
-spec close(Handle :: handle()) -> ok | {error, term()}.
close(Handle) ->
    result(close, safely(fun() -> gpio:close(Handle) end)).

-doc """
Sets a line to be an input or an output.

Only `input` and `output` are accepted; `output_od` is never sent to the `gpio` module.
Anything else answers `{error, {invalid_value, direction, Direction}}` before `gpio` is
called.
""".
-spec set_direction(Handle :: handle(), Line :: line(), Direction :: input | output) ->
    ok | {error, term()}.
set_direction(Handle, Line, Direction) when Direction =:= input; Direction =:= output ->
    case validate_line(Line) of
        ok ->
            result(set_direction, safely(fun() -> gpio:set_direction(Handle, Line, Direction) end));
        {error, _} = Error ->
            Error
    end;
set_direction(_Handle, _Line, Direction) ->
    {error, {invalid_value, direction, Direction}}.

-doc """
Drives a line to the level `0` or `1`.

The level is passed to `gpio:set_level/3` as the integer, which the `gpio` module of every
AtomVM platform accepts. Any other level answers `{error, {invalid_value, level, Level}}`
before `gpio` is called.
""".
-spec set_level(Handle :: handle(), Line :: line(), Level :: 0 | 1) -> ok | {error, term()}.
set_level(Handle, Line, Level) when Level =:= 0; Level =:= 1 ->
    case validate_line(Line) of
        ok -> result(set_level, safely(fun() -> gpio:set_level(Handle, Line, Level) end));
        {error, _} = Error -> Error
    end;
set_level(_Handle, _Line, Level) ->
    {error, {invalid_value, level, Level}}.

-doc """
Reads the level of a line as `1` for high and `0` for low.
""".
-spec read(Handle :: handle(), Line :: line()) -> {ok, 0 | 1} | {error, term()}.
read(Handle, Line) ->
    case validate_line(Line) of
        ok -> read_line(Handle, Line);
        {error, _} = Error -> Error
    end.

-doc """
Whether `Line` has the shape of `t:line/0`: a non-negative integer, `{Bank, Pin}`
with `Bank` from `a` to `k` and `Pin` from `0` to `15`, or `{wl, Pin}` with `Pin`
from `0` to `2`.
""".
-spec valid_line(term()) -> boolean().
valid_line(Line) when is_integer(Line), Line >= 0 ->
    true;
valid_line({wl, Pin}) when is_integer(Pin), Pin >= 0, Pin =< 2 ->
    true;
valid_line({Bank, Pin}) when is_integer(Pin), Pin >= 0, Pin =< 15 ->
    valid_bank(Bank);
valid_line(_) ->
    false.

%% @private
%% The GPIO port banks AtomVM addresses as `a` to `k`.
-spec valid_bank(term()) -> boolean().
valid_bank(a) -> true;
valid_bank(b) -> true;
valid_bank(c) -> true;
valid_bank(d) -> true;
valid_bank(e) -> true;
valid_bank(f) -> true;
valid_bank(g) -> true;
valid_bank(h) -> true;
valid_bank(i) -> true;
valid_bank(j) -> true;
valid_bank(k) -> true;
valid_bank(_) -> false.

%% Reads a line whose shape has been checked: a high or low answer becomes a number, and
%% every error or foreign answer is wrapped under `gpio_error`.
-spec read_line(handle(), line()) -> {ok, 0 | 1} | {error, term()}.
read_line(Handle, Line) ->
    case safely(fun() -> gpio:read(Handle, Line) end) of
        high -> {ok, 1};
        low -> {ok, 0};
        error -> {error, {gpio_error, error}};
        {error, Reason} -> {error, {gpio_error, Reason}};
        Other -> {error, {gpio_error, {bad_return, read, Other}}}
    end.

%% What gpio:open/0 came back with: an error comes back under gpio_error, and anything
%% else is the handle.
-spec opened(term()) -> {ok, handle()} | {error, {gpio_error, term()}}.
opened({error, Reason}) ->
    {error, {gpio_error, Reason}};
opened(error) ->
    {error, {gpio_error, error}};
opened(Handle) ->
    {ok, Handle}.

%% Wraps the answer of a gpio call that returns ok or an error: ok stays, an error tuple
%% and a bare error come back under gpio_error, and a foreign return is named there too.
-spec result(atom(), term()) -> ok | {error, {gpio_error, term()}}.
result(_Name, ok) ->
    ok;
result(_Name, error) ->
    {error, {gpio_error, error}};
result(_Name, {error, Reason}) ->
    {error, {gpio_error, Reason}};
result(Name, Other) ->
    {error, {gpio_error, {bad_return, Name, Other}}}.

%% Checks the shape of a line, naming it when it is wrong.
-spec validate_line(term()) -> ok | {error, {invalid_value, line, term()}}.
validate_line(Line) ->
    case valid_line(Line) of
        true -> ok;
        false -> {error, {invalid_value, line, Line}}
    end.

%% Runs a `gpio` call: what the `gpio` module returns comes back unchanged, and anything
%% it raises becomes a `gpio_failed` error tuple that the callers wrap under `gpio_error`.
-spec safely(fun(() -> term())) -> term().
safely(Fun) ->
    try
        Fun()
    catch
        Class:Reason:_Stack -> {error, {gpio_failed, Class, Reason}}
    end.
