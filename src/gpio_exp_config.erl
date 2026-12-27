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

-module(gpio_exp_config).

-moduledoc """
The configuration of the library, validated once into records, and the registry that maps
an IC to its driver module.

`parse/1` checks the configuration map of `gpio_exp:start/1` and `gpio_exp:start_link/1` and
returns it as a `#config{}` record of `#expander{}` records, or the error term of what is wrong
with it. The records never leave the library; everything above them works on the map as the caller
wrote it.

The registry of this module maps each `ic` to its driver module and to the defaults of the IC: the
`address` to start at when the expander's map gives none, the number of `pins`, and the `initial`
bitmap for the ICs whose output state cannot be read back. Each line names its driver module
through `driver/1`, one clause per module of `src/`: a module named as the value of a clause
reaches the atoms chunk of the beam, which is what keeps it in a pruned AtomVM image.
""".
-export([ic_list/0, parse/1]).
-export_type([config/0, ic/0]).

-include("gpio_exp.hrl").

-doc """
An IC the library can start, as `gpio_exp:ic_list/0` lists.

It is the `ic` of an expander's map and names one line of the registry of this module.
""".
-type ic() ::
    aw9523b
    | ch32v003
    | ch422g
    | mcp23008
    | mcp23017
    | mcp23018
    | pca9554
    | pca9554a
    | pca9555
    | pcf8574
    | pcf8574a
    | pcf8575
    | pi4ioe5v6408
    | tca6408
    | tca8418
    | tca9535
    | tca9554
    | tca9555
    | xl9555.

-doc """
A bus handle the application opened: a port, a pid, or the NIF's resource tuple.
""".
-type i2c_bus() :: port() | {'$i2c', term(), reference()} | pid().

-doc """
The parameters of the bus the library opens.
""".
-type i2c_config() :: map().

-doc """
The configuration map `gpio_exp:start/1` and `gpio_exp:start_link/1` take.

The `i2c` key is needed: the parameters of the bus the library opens, or a bus the
application opened, which the library keeps and never closes.
""".
-type config() :: #{
    i2c => i2c_config() | i2c_bus(),
    expanders := [map()]
}.

-doc """
The ICs the library can start, sorted.

Each is a valid `ic` of an expander's map and names one line of the registry of this module.
""".
-spec ic_list() -> [ic()].
ic_list() ->
    lists:sort(maps:keys(registry())).

-doc """
Validates the configuration map and returns it as the record the library works with.

`{error, Reason}` when the configuration is wrong: nothing is started, and the term says what the
matter is. The error terms are the ones the module doc of `gpio_exp` lists.
""".
-spec parse(config()) -> {ok, #config{}} | {error, term()}.
parse(Config) when is_map(Config) ->
    case top_keys(Config) of
        ok -> expanders(maps:get(expanders, Config), Config);
        {error, _} = Error -> Error
    end;
parse(Config) ->
    {error, {invalid_value, config, Config}}.

%% The keys of the top-level map: `i2c` and `expanders`.
-spec top_keys(map()) -> ok | {error, term()}.
top_keys(Config) ->
    case [Key || Key <- maps:keys(Config), not listed(Key, [i2c, expanders])] of
        [Key | _] ->
            {error, {unknown_key, Key}};
        [] ->
            case maps:is_key(i2c, Config) of
                false ->
                    {error, {missing, {config, i2c}}};
                true ->
                    case maps:is_key(expanders, Config) of
                        false -> {error, {missing, expanders}};
                        true -> ok
                    end
            end
    end.

%% One `#expander{}` per map, in configuration order.
-spec expanders(term(), map()) -> {ok, #config{}} | {error, term()}.
expanders(Maps, Top) when is_list(Maps), Maps =/= [] ->
    case walk(Maps, []) of
        {ok, Expanders} ->
            case duplicates(Expanders) of
                ok ->
                    bus_of(Top, Expanders);
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
expanders(Value, _Top) ->
    {error, {invalid_value, expanders, Value}}.

-spec walk([map()], [#expander{}]) -> {ok, [#expander{}]} | {error, term()}.
walk([], Done) ->
    {ok, lists:reverse(Done)};
walk([Map | Rest], Done) ->
    case expander(Map) of
        {ok, Expander} -> walk(Rest, [Expander | Done]);
        {error, _} = Error -> Error
    end.

-spec duplicates([#expander{}]) -> ok | {error, term()}.
duplicates(Expanders) ->
    Names = [Name || #expander{name = Name} <- Expanders],
    case Names -- lists:usort(Names) of
        [Name | _] -> {error, {duplicate_name, Name}};
        [] -> ok
    end.

%% The bus of the tree: the parameters the library opens are validated here, a
%% handle the caller gave is taken as it is.
-spec bus_of(map(), [#expander{}]) -> {ok, #config{}} | {error, term()}.
bus_of(Top, Expanders) ->
    case maps:find(i2c, Top) of
        {ok, Params} when is_map(Params) ->
            case bus_params(Params) of
                ok ->
                    {ok, #config{i2c = Params, expanders = Expanders}};
                {error, _} = Error ->
                    Error
            end;
        {ok, Handle} ->
            case handle_check(Handle) of
                ok ->
                    {ok, #config{bus = Handle, expanders = Expanders}};
                {error, _} = Error ->
                    Error
            end
    end.

%% The parameters of the bus the library opens: `scl` and `sda` are required
%% non-negative integers, and the optionals the `i2c` module of the platform knows
%% are checked when they are there; every other key is passed on as given, its form
%% the platform's to decide.
-spec bus_params(map()) -> ok | {error, term()}.
bus_params(Params) when is_map(Params) ->
    case required(scl, Params) of
        ok ->
            case required(sda, Params) of
                ok ->
                    case optional(clock_speed_hz, Params) of
                        ok ->
                            case optional(use_nif, Params) of
                                ok -> optional(send_timeout_ms, Params);
                                {error, _} = Error -> Error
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

%% A bus the application opened: a port the port driver returned, a pid of a bus
%% server, or the resource tuple the NIFs returned.
-spec handle_check(term()) -> ok | {error, term()}.
handle_check(Handle) ->
    case is_i2c_bus(Handle) of
        true -> ok;
        false -> {error, {invalid_value, i2c, Handle}}
    end.

%% The shapes `i2c:open/1` returns: the port driver's port and the NIF variant's
%% resource tuple, and the pid of a bus server.
-spec is_i2c_bus(term()) -> boolean().
is_i2c_bus(Handle) when is_port(Handle); is_pid(Handle) ->
    true;
is_i2c_bus({Tag, _Term, Ref}) when is_atom(Tag), is_reference(Ref) ->
    true;
is_i2c_bus(_) ->
    false.

%% A required bus parameter: a non-negative integer.
-spec required(scl | sda, map()) -> ok | {error, term()}.
required(Key, Params) ->
    case maps:find(Key, Params) of
        {ok, Pin} when is_integer(Pin), Pin >= 0 -> ok;
        {ok, Value} -> {error, {invalid_value, {i2c, Key}, Value}};
        error -> {error, {missing, {i2c, Key}}}
    end.

%% An optional bus parameter, checked when it is there.
-spec optional(clock_speed_hz | use_nif | send_timeout_ms, map()) -> ok | {error, term()}.
optional(clock_speed_hz, Params) ->
    case maps:find(clock_speed_hz, Params) of
        {ok, Hz} when is_integer(Hz), Hz > 0 -> ok;
        {ok, Value} -> {error, {invalid_value, {i2c, clock_speed_hz}, Value}};
        error -> ok
    end;
optional(use_nif, Params) ->
    case maps:find(use_nif, Params) of
        {ok, UseNif} when is_boolean(UseNif) -> ok;
        {ok, Value} -> {error, {invalid_value, {i2c, use_nif}, Value}};
        error -> ok
    end;
optional(send_timeout_ms, Params) ->
    case maps:find(send_timeout_ms, Params) of
        {ok, Ms} when is_integer(Ms), Ms > 0 -> ok;
        {ok, infinity} -> ok;
        {ok, Value} -> {error, {invalid_value, {i2c, send_timeout_ms}, Value}};
        error -> ok
    end.

%% One expander map against its registry line: unknown keys out, defaults in.
-spec expander(map()) -> {ok, #expander{}} | {error, term()}.
expander(Map) when is_map(Map) ->
    case [Key || Key <- maps:keys(Map), not listed(Key, known_keys())] of
        [Key | _] ->
            {error, {unknown_key, Key}};
        [] ->
            ic(maps:get(ic, Map, none), Map)
    end;
expander(Value) ->
    {error, {invalid_value, expander, Value}}.

-spec known_keys() -> [atom()].
known_keys() ->
    [ic, name, address, initial, optional, retry_ms].

%% @private
%% Whether `Term` is one of the elements of `List`.
-spec listed(term(), [term()]) -> boolean().
listed(_Term, []) ->
    false;
listed(Term, [Term | _]) ->
    true;
listed(Term, [_ | Rest]) ->
    listed(Term, Rest).

-spec ic(term(), map()) -> {ok, #expander{}} | {error, term()}.
ic(none, _Map) ->
    {error, no_ic};
ic(Ic, _Map) when not is_atom(Ic) ->
    {error, {invalid_value, ic, Ic}};
ic(Ic, Map) ->
    case maps:find(Ic, registry()) of
        error ->
            {error, {invalid_value, ic, Ic}};
        {ok, {Module, Defaults}} ->
            name(maps:get(name, Map, none), Map, Module, Defaults)
    end.

-spec name(term(), map(), module(), map()) -> {ok, #expander{}} | {error, term()}.
name(none, _Map, _Module, _Defaults) ->
    {error, no_name};
name(Name, _Map, _Module, _Defaults) when not is_atom(Name) ->
    {error, {invalid_value, name, Name}};
name(Name, Map, Module, Defaults) ->
    Address =
        case maps:find(address, Map) of
            {ok, A} -> {ok, A};
            error -> maps:find(address, Defaults)
        end,
    address(Address, Name, Map, Module, Defaults).

-spec address({ok, term()} | error, atom(), map(), module(), map()) ->
    {ok, #expander{}} | {error, term()}.
address(error, _Name, _Map, _Module, _Defaults) ->
    {error, {missing, address}};
address({ok, Address}, Name, Map, Module, Defaults) when
    is_integer(Address), Address >= 0, Address =< 127
->
    Pins = maps:get(pins, Defaults),
    Initial =
        case maps:find(initial, Map) of
            {ok, I} ->
                {ok, I};
            error ->
                case maps:find(initial, Defaults) of
                    {ok, I} -> {ok, I};
                    error -> {ok, 0}
                end
        end,
    initial(Initial, Name, Address, Pins, Map, Module, Defaults);
address({ok, Value}, _Name, _Map, _Module, _Defaults) ->
    {error, {invalid_value, address, Value}}.

-spec initial({ok, term()}, atom(), 0..127, pos_integer(), map(), module(), map()) ->
    {ok, #expander{}} | {error, term()}.
initial({ok, Initial}, Name, Address, Pins, Map, Module, _Defaults) when
    is_integer(Initial), Initial >= 0, Initial < (1 bsl Pins)
->
    RetryMs = maps:get(retry_ms, Map, ?DEFAULT_RETRY_MS),
    Optional = maps:get(optional, Map, false),
    case valid_retry_ms(RetryMs) of
        ok ->
            case valid_optional(Optional) of
                ok ->
                    {ok, #expander{
                        name = Name,
                        ic = maps:get(ic, Map),
                        driver = Module,
                        address = Address,
                        pins = Pins,
                        initial = Initial,
                        retry_ms = RetryMs,
                        optional = Optional
                    }};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
initial({ok, Initial}, _Name, _Address, _Pins, _Map, _Module, _Defaults) ->
    {error, {invalid_value, initial, Initial}}.

%% A retry period is an integer of at least `?MIN_RETRY_MS` milliseconds.
-spec valid_retry_ms(term()) -> ok | {error, {invalid_value, retry_ms, term()}}.
valid_retry_ms(RetryMs) when
    is_integer(RetryMs), RetryMs >= ?MIN_RETRY_MS
->
    ok;
valid_retry_ms(RetryMs) ->
    {error, {invalid_value, retry_ms, RetryMs}}.

%% The optional flag is a boolean.
-spec valid_optional(term()) -> ok | {error, {invalid_value, optional, term()}}.
valid_optional(Optional) when is_boolean(Optional) ->
    ok;
valid_optional(Optional) ->
    {error, {invalid_value, optional, Optional}}.

%% The map holds the defaults every user of the IC gets, which the user's map
%% overrides; a family with variants adds one line per variant. `pins` is on every
%% line; `address` is on the lines whose IC has a power-up address, `initial` on the
%% lines whose IC cannot be read back.
-spec registry() -> #{atom() => {module(), map()}}.
registry() ->
    #{
        pi4ioe5v6408 => {driver(pi4ioe5v6408), #{pins => 8}},
        pca9554 => {driver(pca9554), #{pins => 8, address => 16#20}},
        pca9554a => {driver(pca9554a), #{pins => 8, address => 16#38}},
        pca9555 => {driver(pca9555), #{pins => 16, address => 16#20}},
        tca6408 => {driver(tca6408), #{pins => 8, address => 16#20}},
        tca8418 => {driver(tca8418), #{pins => 18, address => 16#34}},
        tca9535 => {driver(tca9535), #{pins => 16, address => 16#20}},
        tca9554 => {driver(tca9554), #{pins => 8, address => 16#20}},
        tca9555 => {driver(tca9555), #{pins => 16, address => 16#20}},
        xl9555 => {driver(xl9555), #{pins => 16, address => 16#20}},
        pcf8574 => {driver(pcf8574), #{pins => 8, address => 16#20, initial => 16#FF}},
        pcf8574a => {driver(pcf8574a), #{pins => 8, address => 16#38, initial => 16#FF}},
        pcf8575 => {driver(pcf8575), #{pins => 16, address => 16#20, initial => 16#FFFF}},
        mcp23008 => {driver(mcp23008), #{pins => 8, address => 16#20}},
        mcp23017 => {driver(mcp23017), #{pins => 16, address => 16#20}},
        mcp23018 => {driver(mcp23018), #{pins => 16, address => 16#20}},
        aw9523b => {driver(aw9523b), #{pins => 16, address => 16#58}},
        ch32v003 => {driver(ch32v003), #{pins => 8, address => 16#24, initial => 16#00}},
        ch422g => {driver(ch422g), #{pins => 12, address => 16#24, initial => 16#FFF}}
    }.

%% The driver module of an IC, one clause per driver module of `src/`. A module named
%% as the value of a clause reaches the atoms chunk of the beam, where packbeam finds
%% it; named inside the map above it would stay in the literal pool, which packbeam
%% reads in a `.beam` file but not in the image it makes of a dependency before it
%% prunes.
-spec driver(ic()) -> module().
driver(pi4ioe5v6408) -> gpio_exp_pi4io;
driver(pca9554) -> gpio_exp_pca9554;
driver(pca9554a) -> gpio_exp_pca9554;
driver(pca9555) -> gpio_exp_pca9555;
driver(tca6408) -> gpio_exp_pca9554;
driver(tca8418) -> gpio_exp_tca8418;
driver(tca9535) -> gpio_exp_pca9555;
driver(tca9554) -> gpio_exp_pca9554;
driver(tca9555) -> gpio_exp_pca9555;
driver(xl9555) -> gpio_exp_pca9555;
driver(pcf8574) -> gpio_exp_pcf857x;
driver(pcf8574a) -> gpio_exp_pcf857x;
driver(pcf8575) -> gpio_exp_pcf857x;
driver(mcp23008) -> gpio_exp_mcp230xx;
driver(mcp23017) -> gpio_exp_mcp230xx;
driver(mcp23018) -> gpio_exp_mcp230xx;
driver(aw9523b) -> gpio_exp_aw9523;
driver(ch32v003) -> gpio_exp_ch32v003;
driver(ch422g) -> gpio_exp_ch422g.
