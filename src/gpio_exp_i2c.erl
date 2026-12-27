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

-module(gpio_exp_i2c).

-moduledoc """
Register access over the AtomVM `i2c` module, for drivers of IO expanders.

Every expander driver talks to its device through these functions, in terms of 8-bit
registers: read a register, read `N` consecutive registers, write a register, change some
bits of a register without disturbing the rest, and - for the ICs that have no register
pointer, such as the PCF8574 - read and write raw bytes without one. Each call is one
`i2c` operation, so a bus shared with other code stays consistent.

No function here tells whether a device is present: which register identifies a device
differs per IC, so every driver checks its own in `init/1`.

## The port driver and the NIF

On the ESP32 the `i2c` module has two implementations behind the same functions: a port
driver, where each transfer runs in the port's own context, and a NIF, where it runs
inside the call. `open/1` works with either: `use_nif => true` asks for the NIF, and
without it the port driver opens the bus. Nothing here depends on which one is in use, so
a driver works with both unchanged.

The Pico and the STM32 have one implementation each, a process that owns the peripheral;
there `use_nif` makes no difference.

The two differ where they fail. On the ESP32:

| | Port driver | NIF |
| --- | --- | --- |
| A call on a closed bus | `{error, {i2c_error, noproc}}` | Raises `badarg`, which becomes `{error, {i2c_error, {i2c_failed, error, badarg}}}` |
| `send_timeout_ms` | Not read: a transfer waits as long as the device holds the bus | Bounds each transfer, 500 ms unless given; `infinity` waits without limit |
| Left out of the build | `open/1` fails as on a bad parameter: `{error, {i2c_error, {i2c_failed, error, badarg}}}` | `{error, {i2c_error, {variant_unavailable, nif}}}` |

Either can be left out of an AtomVM build, as `CONFIG_AVM_ENABLE_I2C_PORT_DRIVER` and
`CONFIG_AVM_ENABLE_I2C_RESOURCE_NIFS` are separate options, both on by default.

## Errors

Nothing raises out of these functions. Every failure of the transport comes back as
`{error, {i2c_error, Reason}}`: a call the `i2c` module answers with `{error, Reason}`, an
exception it raises as `{i2c_failed, Class, Exception}`, a short read as
`{short_read, Got, Wanted}`, a foreign return as `{bad_return, Name, Term}`, and an `open/1`
whose NIF variant is not in the build as `{variant_unavailable, nif}`.

Argument checks made here before the transport is called stay distinct from transport
failures: `{error, {invalid_value, Key, Value}}`, `{error, {bad_count, Count}}`,
`{error, {bad_data, Data}}` and `{error, empty_write}` are not wrapped in `i2c_error`.

The transaction functions of `begin_transmission/2` and `end_transmission/1` are not used:
a crash between them leaves the bus locked.

The `i2c` module exists only on AtomVM. On host Erlang the eunit suite runs the drivers
against the stand-in `test/i2c.erl`, which has the same exports and opens a bus with
either variant.
""".
-export([
    close/1, open/1, read_bytes/3, read_reg/3, read_regs/4, write_bytes/3, write_reg/4
]).
-export_type([address/0, bus/0, register/0]).

-doc """
The handle that `i2c:open/1` returns. On the ESP32 it is a port, or `{'$i2c', Resource,
Reference()}` when `use_nif` was `true`; on the Pico and the STM32 it is the process that
owns the peripheral. Treat it as opaque.
""".
-type bus() :: term().

-doc """
A 7-bit I2C device address.
""".
-type address() :: 0..127.

-doc """
An 8-bit register address.
""".
-type register() :: 0..255.

-doc """
Opens an I2C bus, with the port driver or with the NIF.

`Params` holds the parameters of `i2c:open/1`, as a map: `sda`, `scl`, `clock_speed_hz`,
`peripheral`, `send_timeout_ms` and `use_nif`. The module doc says what the last two do.
The rest mean what the platform's `i2c` module makes of them: on the ESP32 `scl`, `sda`
and `clock_speed_hz` are required and `peripheral` is `0` unless given, a string or a
binary such as `"i2c0"`; the Pico (`0` or `1`) and the STM32 (`1..4`) take an integer.
Every value is passed on to `i2c:open/1` as given.

> #### Note {: .info}
>
> The bus is open before the device answers: a wiring mistake shows up as
> `{error, {i2c_error, _}}` from the first read or write, not from this call.

`use_nif` has to be a boolean. The `i2c` module takes any other value as a request for the
port driver, so another value is refused here with `{error, {invalid_value, use_nif,
Value}}` instead of opening the other kind of bus. A `Params` that is not a map answers
`{error, {invalid_value, i2c, Params}}`.
""".
-spec open(map()) -> {ok, bus()} | {error, term()}.
open(#{use_nif := UseNif}) when not is_boolean(UseNif) ->
    {error, {invalid_value, use_nif, UseNif}};
open(#{use_nif := true} = Params) ->
    case safely(fun() -> i2c:open(maps:to_list(Params)) end) of
        %% The NIFs are not in the VM, so i2c:open/1 ran its stub for them.
        {error, {i2c_failed, error, undef}} ->
            {error, {i2c_error, {variant_unavailable, nif}}};
        Other ->
            opened(Other)
    end;
open(Params) when is_map(Params) ->
    opened(safely(fun() -> i2c:open(maps:to_list(Params)) end));
open(Params) when not is_map(Params) ->
    {error, {invalid_value, i2c, Params}}.

-doc """
Closes a bus that `open/1` returned.
""".
-spec close(bus()) -> ok | {error, term()}.
close(Bus) ->
    result(close, safely(fun() -> i2c:close(Bus) end)).

-doc """
Reads one register.
""".
-spec read_reg(bus(), address(), register()) -> {ok, byte()} | {error, term()}.
read_reg(Bus, Address, Register) ->
    case read_regs(Bus, Address, Register, 1) of
        {ok, <<Byte:8>>} -> {ok, Byte};
        {error, _} = Error -> Error
    end.

-doc """
Reads `Count` consecutive registers, starting at `Register`.

The device's register pointer advances by one for each byte. A `Count` that is not a positive
integer answers `{error, {bad_count, Count}}`.
""".
-spec read_regs(bus(), address(), register(), pos_integer()) ->
    {ok, binary()} | {error, term()}.
read_regs(Bus, Address, Register, Count) when is_integer(Count), Count >= 1 ->
    read_result(Count, safely(fun() -> i2c:read_bytes(Bus, Address, Register, Count) end));
read_regs(_Bus, _Address, _Register, Count) ->
    {error, {bad_count, Count}}.

-doc """
Writes `Data` to one register, or to consecutive registers when `Data` has several bytes.

An integer is one byte, so it has to be between 0 and 255. A wider value is refused with
`{error, {bad_data, Data}}` rather than truncated: on every AtomVM target only its low
byte would reach the device. Pass a binary for a register that is wider than 8 bits. A `Data`
that is neither an integer in 0..255 nor a binary answers `{error, {bad_data, Data}}`.
""".
-spec write_reg(bus(), address(), register(), byte() | binary()) -> ok | {error, term()}.
write_reg(_Bus, _Address, _Register, <<>>) ->
    {error, empty_write};
write_reg(Bus, Address, Register, Data) when is_integer(Data), 0 =< Data, Data =< 255 ->
    write_reg(Bus, Address, Register, <<Data:8>>);
write_reg(_Bus, _Address, _Register, Data) when is_integer(Data) ->
    {error, {bad_data, Data}};
write_reg(Bus, Address, Register, Data) when is_binary(Data) ->
    result(
        write_bytes,
        safely(fun() -> i2c:write_bytes(Bus, Address, Register, Data) end)
    );
write_reg(_Bus, _Address, _Register, Data) ->
    {error, {bad_data, Data}}.

-doc """
Reads `Count` bytes from a device that has no register pointer.

The bytes are the device's data, from its first register on. This is the read the PCF8574
and the PCF8575 get their port levels with. A `Count` that is not a positive integer answers
`{error, {bad_count, Count}}`.
""".
-spec read_bytes(bus(), address(), pos_integer()) -> {ok, binary()} | {error, term()}.
read_bytes(Bus, Address, Count) when is_integer(Count), Count >= 1 ->
    read_result(Count, safely(fun() -> i2c:read_bytes(Bus, Address, Count) end));
read_bytes(_Bus, _Address, Count) ->
    {error, {bad_count, Count}}.

-doc """
Writes `Data` to a device that has no register pointer.

The bytes are the device's data, to its first register on. This is the write the PCF8574
and the PCF8575 get their port levels with, and the only one: those ICs have no command
byte, so the first byte of a write is data. A `Data` that is neither an integer in 0..255 nor
a binary answers `{error, {bad_data, Data}}`.
""".
-spec write_bytes(bus(), address(), byte() | binary()) -> ok | {error, term()}.
write_bytes(_Bus, _Address, <<>>) ->
    {error, empty_write};
write_bytes(Bus, Address, Data) when is_integer(Data), 0 =< Data, Data =< 255 ->
    write_bytes(Bus, Address, <<Data:8>>);
write_bytes(_Bus, _Address, Data) when is_integer(Data) ->
    {error, {bad_data, Data}};
write_bytes(Bus, Address, Data) when is_binary(Data) ->
    result(write_bytes, safely(fun() -> i2c:write_bytes(Bus, Address, Data) end));
write_bytes(_Bus, _Address, Data) ->
    {error, {bad_data, Data}}.

%% What a read of `Count` bytes came back with: a short read, an error and a
%% foreign return each named and wrapped under `i2c_error`.
-spec read_result(pos_integer(), term()) -> {ok, binary()} | {error, {i2c_error, term()}}.
read_result(Count, {ok, Data}) when is_binary(Data), byte_size(Data) =:= Count ->
    {ok, Data};
read_result(Count, {ok, Data}) when is_binary(Data) ->
    {error, {i2c_error, {short_read, byte_size(Data), Count}}};
read_result(_Count, {error, Reason}) ->
    {error, {i2c_error, Reason}};
read_result(_Count, Other) ->
    {error, {i2c_error, {bad_return, read_bytes, Other}}}.

%% What a call that answers ok came back with: ok, an error under `i2c_error`, or a
%% foreign return, named and wrapped the same way.
-spec result(atom(), term()) -> ok | {error, {i2c_error, term()}}.
result(_Name, ok) ->
    ok;
result(_Name, {error, Reason}) ->
    {error, {i2c_error, Reason}};
result(Name, Other) ->
    {error, {i2c_error, {bad_return, Name, Other}}}.

%% What i2c:open/1 came back with: an error comes back under i2c_error, and anything
%% else is the bus.
-spec opened(term()) -> {ok, bus()} | {error, {i2c_error, term()}}.
opened({error, Reason}) ->
    {error, {i2c_error, Reason}};
opened(Bus) ->
    {ok, Bus}.

%% Runs an `i2c` call: what the `i2c` module returns comes back unchanged, and anything
%% it raises becomes an `i2c_failed` error tuple that the callers wrap under `i2c_error`.
-spec safely(fun(() -> term())) -> term().
safely(Fun) ->
    try
        Fun()
    catch
        Class:Reason:_Stack -> {error, {i2c_failed, Class, Reason}}
    end.
