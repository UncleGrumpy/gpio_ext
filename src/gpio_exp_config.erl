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

An expander is driven over I2C when its IC has a 7-bit address, or over GPIO lines when its IC is
one of the GPIO-driven devices of the registry. The top-level `gpio` key carries the parameters of
the `gpio` module, empty today, and is required whenever an expander is GPIO-driven, just as `i2c`
is required whenever one is driven over I2C. The `i2c` key may also name a bus the application
opened, which the library keeps and never closes. The top-level `board` key names a
board whose pin functions `m:gpio_exp_boards` knows, or `custom` for the
`PIN_FUNCTIONS_CUSTOM` map of the header, and `pin_functions` carries a custom map of pin
functions in the same shape; both are resolved into the `functions` of each expander, the
custom entry of a pin winning over the board's. A board entry naming no configured expander is
ignored, while a custom entry naming none is refused.

The registry of this module maps each `ic` to its driver module and to the defaults of the IC: the
`address` to start at when the expander's map gives none, the number of `pins`, the `transport`,
whether the IC is `chainable`, the `lines` a GPIO-driven IC needs and the `optional_lines` it may
take, and the `initial` bitmap for the ICs whose output state cannot be read back. Each line names
its driver module through `driver/1`, one clause per module of `src/`: a module named as the value
of a clause reaches the atoms chunk of the beam, which is what keeps it in a pruned AtomVM image.
""".
-export([ic_list/0, parse/1, single_pin_drive/1]).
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
    | hc138
    | hc164
    | hc165
    | hc4051
    | hc4067
    | hc595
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

The `i2c` key is required exactly when an expander is I2C-driven, and `gpio` is independent of it;
each expander has the transport its IC needs.
""".
-type config() :: #{
    i2c => i2c_config() | i2c_bus(),
    gpio => map(),
    board => atom(),
    pin_functions => map(),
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
Whether an IC takes one pin per drive.

True for the 74HC138 and the two multiplexers, whose one connected channel makes a
whole-expander drive impossible; `false` for every other IC. `write/2` and
`set_direction/2` refuse such an IC up front, before any pin is driven.
""".
-spec single_pin_drive(Ic :: ic()) -> boolean().
single_pin_drive(Ic) ->
    {_Module, Defaults} = maps:get(Ic, registry()),
    maps:get(single_pin_drive, Defaults, false).

-doc """
Validates the configuration map and returns it as the record the library works with.

`{error, Reason}` when the configuration is wrong: nothing is started, and the term says what the
matter is. The error terms are the ones the module doc of `gpio_exp` lists.
""".
-spec parse(config()) -> {ok, #config{}} | {error, term()}.
parse(Config) when is_map(Config) ->
    case top_keys(Config) of
        ok ->
            case gpio_params(Config) of
                {ok, Gpio} ->
                    case expanders(maps:get(expanders, Config)) of
                        {ok, Expanders} ->
                            resolve(Config, Gpio, Expanders);
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
parse(Config) ->
    {error, {invalid_value, config, Config}}.

%% The keys of the top-level map: known keys only, and `expanders`.
-spec top_keys(map()) -> ok | {error, term()}.
top_keys(Config) ->
    case [Key || Key <- maps:keys(Config), not listed(Key, top_known_keys())] of
        [Key | _] ->
            {error, {unknown_key, Key}};
        [] ->
            case maps:is_key(expanders, Config) of
                false -> {error, {missing, expanders}};
                true -> ok
            end
    end.

-spec top_known_keys() -> [atom()].
top_known_keys() ->
    [i2c, gpio, board, pin_functions, expanders].

%% The parameters of the `gpio` module: a map, empty today.
-spec gpio_params(map()) -> {ok, undefined | map()} | {error, term()}.
gpio_params(Config) ->
    case maps:find(gpio, Config) of
        error ->
            {ok, undefined};
        {ok, Params} when is_map(Params) ->
            case maps:keys(Params) of
                [] ->
                    {ok, Params};
                [Key | _] ->
                    {error, {unknown_key, {gpio, Key}}}
            end;
        {ok, Value} ->
            {error, {invalid_value, gpio, Value}}
    end.

%% One `#expander{}` per map, in configuration order.
-spec expanders(term()) -> {ok, [#expander{}]} | {error, term()}.
expanders(Maps) when is_list(Maps), Maps =/= [] ->
    walk(Maps, []);
expanders(Value) ->
    {error, {invalid_value, expanders, Value}}.

-spec walk([map()], [#expander{}]) -> {ok, [#expander{}]} | {error, term()}.
walk([], Done) ->
    {ok, lists:reverse(Done)};
walk([Map | Rest], Done) ->
    case expander(Map) of
        {ok, Expander} -> walk(Rest, [Expander | Done]);
        {error, _} = Error -> Error
    end.

%% The rest of the validation, in the documented order: duplicate names, duplicate lines,
%% transports, board, pin_functions, and the merge into the records.
-spec resolve(map(), undefined | map(), [#expander{}]) -> {ok, #config{}} | {error, term()}.
resolve(Top, Gpio, Expanders) ->
    case duplicates(Expanders) of
        ok ->
            case duplicate_lines(Expanders) of
                ok ->
                    case transports(Top, Expanders) of
                        ok ->
                            case board_functions(Top) of
                                {ok, BoardMap} ->
                                    case custom_functions(Top, Expanders) of
                                        {ok, CustomMap} ->
                                            Merged = merge_functions(
                                                Expanders, BoardMap, CustomMap
                                            ),
                                            {ok, config_record(Top, Gpio, Merged)};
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
            end;
        {error, _} = Error ->
            Error
    end.

-spec duplicates([#expander{}]) -> ok | {error, term()}.
duplicates(Expanders) ->
    Names = [Name || #expander{name = Name} <- Expanders],
    case Names -- lists:usort(Names) of
        [Name | _] -> {error, {duplicate_name, Name}};
        [] -> ok
    end.

%% No two expanders name one physical line, compared as terms.
-spec duplicate_lines([#expander{}]) -> ok | {error, {duplicate_line, term()}}.
duplicate_lines(Expanders) ->
    duplicate_lines(Expanders, []).

-spec duplicate_lines([#expander{}], [term()]) -> ok | {error, {duplicate_line, term()}}.
duplicate_lines([], _Seen) ->
    ok;
duplicate_lines([#expander{lines = Lines} | Rest], Seen) ->
    case first_repeated(lists:sort(maps:values(Lines)), Seen) of
        {ok, NewSeen} -> duplicate_lines(Rest, NewSeen);
        {error, _} = Error -> Error
    end.

-spec first_repeated([term()], [term()]) -> {ok, [term()]} | {error, {duplicate_line, term()}}.
first_repeated([], Seen) ->
    {ok, Seen};
first_repeated([Line | Rest], Seen) ->
    case listed(Line, Seen) of
        true -> {error, {duplicate_line, Line}};
        false -> first_repeated(Rest, [Line | Seen])
    end.

%% Every expander has the transport it needs: `gpio` for a GPIO-driven IC, `i2c` for an
%% I2C IC. The `i2c` parameters are checked when they are given.
-spec transports(map(), [#expander{}]) -> ok | {error, term()}.
transports(Top, Expanders) ->
    case needed_transports(Top, Expanders) of
        ok -> bus_params_check(Top);
        {error, _} = Error -> Error
    end.

-spec needed_transports(map(), [#expander{}]) -> ok | {error, term()}.
needed_transports(_Top, []) ->
    ok;
needed_transports(Top, [Expander | Rest]) ->
    case expander_transport(Top, Expander) of
        ok -> needed_transports(Top, Rest);
        {error, _} = Error -> Error
    end.

-spec expander_transport(map(), #expander{}) -> ok | {error, term()}.
expander_transport(Top, Expander) ->
    case transport(Expander) of
        gpio ->
            case maps:is_key(gpio, Top) of
                true -> ok;
                false -> {error, {missing, gpio}}
            end;
        i2c ->
            case maps:is_key(i2c, Top) of
                true -> ok;
                false -> {error, {missing, {config, i2c}}}
            end
    end.

-spec transport(#expander{}) -> i2c | gpio.
transport(#expander{ic = Ic}) ->
    {_Module, Defaults} = maps:get(Ic, registry()),
    maps:get(transport, Defaults).

-spec bus_params_check(map()) -> ok | {error, term()}.
bus_params_check(Top) ->
    case maps:find(i2c, Top) of
        {ok, Params} when is_map(Params) ->
            bus_params(Params);
        {ok, Handle} ->
            handle_check(Handle);
        error ->
            ok
    end.

%% The board's pin function map, or an empty map when no board is named.
-spec board_functions(map()) -> {ok, map()} | {error, term()}.
board_functions(Top) ->
    case maps:find(board, Top) of
        error ->
            {ok, #{}};
        {ok, Board} when is_atom(Board) ->
            gpio_exp_boards:map(Board);
        {ok, Value} ->
            {error, {invalid_value, board, Value}}
    end.

%% The custom pin function map, checked entry by entry against the configured expanders.
-spec custom_functions(map(), [#expander{}]) -> {ok, map()} | {error, term()}.
custom_functions(Top, Expanders) ->
    case maps:find(pin_functions, Top) of
        error ->
            {ok, #{}};
        {ok, Functions} when is_map(Functions) ->
            custom_entries(maps:to_list(Functions), Expanders, #{});
        {ok, Value} ->
            {error, {invalid_value, pin_functions, Value}}
    end.

-spec custom_entries([{term(), term()}], [#expander{}], map()) -> {ok, map()} | {error, term()}.
custom_entries([], _Expanders, Done) ->
    {ok, Done};
custom_entries([{Key, Pins} | Rest], Expanders, Done) ->
    case valid_pin_key(Key) of
        false ->
            {error, {invalid_value, pin_functions, Key}};
        true ->
            case matching_expanders(Key, Expanders) of
                [] ->
                    {error, {unknown_expander, Key}};
                [Expander | _] ->
                    case valid_pins(Pins, Expander) of
                        {ok, PinMap} ->
                            custom_entries(Rest, Expanders, Done#{Key => PinMap});
                        {error, _} = Error ->
                            Error
                    end
            end
    end.

%% A key of the custom map: `{Ic, Address}` with `Ic` an atom and `Address` the 7-bit
%% range, or a bare atom naming a GPIO-driven expander.
-spec valid_pin_key(term()) -> boolean().
valid_pin_key({Ic, Address}) when is_atom(Ic), is_integer(Address), Address >= 0, Address =< 127 ->
    true;
valid_pin_key(Key) when is_atom(Key) ->
    true;
valid_pin_key(_) ->
    false.

-spec valid_pins(term(), #expander{}) -> {ok, map()} | {error, term()}.
valid_pins(Pins, #expander{pins = Count}) when is_map(Pins) ->
    valid_pin_entries(maps:to_list(Pins), Count, #{});
valid_pins(Value, _Expander) ->
    {error, {invalid_value, pin_functions, Value}}.

-spec valid_pin_entries([{term(), term()}], pos_integer(), map()) -> {ok, map()} | {error, term()}.
valid_pin_entries([], _Count, Done) ->
    {ok, Done};
valid_pin_entries([{Pin, Function} | Rest], Count, Done) when
    is_integer(Pin), Pin >= 0, Pin < Count
->
    case is_atom(Function) of
        true -> valid_pin_entries(Rest, Count, Done#{Pin => Function});
        false -> {error, {invalid_value, function, Function}}
    end;
valid_pin_entries([{Pin, _Function} | _Rest], _Count, _Done) ->
    {error, {invalid_value, pin, Pin}}.

-spec matching_expanders(term(), [#expander{}]) -> [#expander{}].
matching_expanders(Key, Expanders) ->
    [Expander || Expander <- Expanders, identity(Expander) =:= Key].

%% An I2C expander is identified by its IC and address, a GPIO-driven one by its name.
-spec identity(#expander{}) -> term().
identity(#expander{ic = Ic, name = Name} = Expander) ->
    case transport(Expander) of
        gpio -> Name;
        i2c -> {Ic, Expander#expander.address}
    end.

-spec merge_functions([#expander{}], map(), map()) -> [#expander{}].
merge_functions(Expanders, BoardMap, CustomMap) ->
    [
        Expander#expander{
            functions = maps:merge(
                maps:get(identity(Expander), BoardMap, #{}),
                maps:get(identity(Expander), CustomMap, #{})
            )
        }
     || Expander <- Expanders
    ].

-spec config_record(map(), undefined | map(), [#expander{}]) -> #config{}.
config_record(Top, Gpio, Expanders) ->
    case maps:find(i2c, Top) of
        {ok, Params} when is_map(Params) ->
            #config{
                i2c = maps:get(i2c, Top, undefined),
                gpio = Gpio,
                expanders = Expanders
            };
        {ok, Handle} ->
            #config{
                i2c = undefined,
                bus = Handle,
                gpio = Gpio,
                expanders = Expanders
            };
        error ->
            #config{
                i2c = undefined,
                gpio = Gpio,
                expanders = Expanders
            }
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
    [ic, name, address, lines, chips, initial, optional, retry_ms].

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
    case maps:get(transport, Defaults) of
        i2c -> i2c_address(Name, Map, Module, Defaults);
        gpio -> gpio_lines(Name, Map, Module, Defaults)
    end.

%% An I2C expander: an address, no lines, and a single chip.
-spec i2c_address(atom(), map(), module(), map()) -> {ok, #expander{}} | {error, term()}.
i2c_address(Name, Map, Module, Defaults) ->
    case maps:find(lines, Map) of
        {ok, Value} ->
            {error, {invalid_value, lines, Value}};
        error ->
            Address =
                case maps:find(address, Map) of
                    {ok, A} -> {ok, A};
                    error -> maps:find(address, Defaults)
                end,
            address(Address, Name, Map, Module, Defaults)
    end.

-spec address({ok, term()} | error, atom(), map(), module(), map()) ->
    {ok, #expander{}} | {error, term()}.
address(error, _Name, _Map, _Module, _Defaults) ->
    {error, {missing, address}};
address({ok, Address}, Name, Map, Module, Defaults) when
    is_integer(Address), Address >= 0, Address =< 127
->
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
    case chips(Map, Defaults) of
        {ok, Chips} ->
            Pins = maps:get(pins, Defaults) * Chips,
            initial(Initial, Name, Map, Module, Defaults, Address, #{}, Chips, Pins);
        {error, _} = Error ->
            Error
    end;
address({ok, Value}, _Name, _Map, _Module, _Defaults) ->
    {error, {invalid_value, address, Value}}.

%% A GPIO-driven expander: lines, no address, no initial bitmap, an optional chip chain.
-spec gpio_lines(atom(), map(), module(), map()) -> {ok, #expander{}} | {error, term()}.
gpio_lines(Name, Map, Module, Defaults) ->
    case maps:find(address, Map) of
        {ok, Value} ->
            {error, {invalid_value, address, Value}};
        error ->
            case lines(maps:find(lines, Map), Defaults) of
                {ok, Lines} ->
                    case chips(Map, Defaults) of
                        {ok, Chips} ->
                            case maps:find(initial, Map) of
                                {ok, Initial} ->
                                    {error, {invalid_value, initial, Initial}};
                                error ->
                                    Pins = maps:get(pins, Defaults) * Chips,
                                    initial(
                                        {ok, 0},
                                        Name,
                                        Map,
                                        Module,
                                        Defaults,
                                        undefined,
                                        Lines,
                                        Chips,
                                        Pins
                                    )
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end
    end.

%% The lines of a GPIO-driven IC: only the roles its registry line names, every
%% required role present, every line of the shape `gpio_exp_gpio:line/0` takes. The order
%% of the roles is the registry's, required roles first.
-spec lines({ok, term()} | error, map()) -> {ok, map()} | {error, term()}.
lines({ok, Map}, Defaults) when is_map(Map) ->
    Required = maps:get(lines, Defaults),
    Optional = maps:get(optional_lines, Defaults, []),
    case unknown_roles(maps:keys(Map), Required ++ Optional) of
        {error, _} = Error ->
            Error;
        ok ->
            case missing_role(Required, Map) of
                {error, _} = Error ->
                    Error;
                ok ->
                    case bad_line(Required ++ Optional, Map) of
                        ok -> {ok, Map};
                        {error, _} = Error -> Error
                    end
            end
    end;
lines({ok, Value}, _Defaults) ->
    {error, {invalid_value, lines, Value}};
lines(error, Defaults) ->
    lines({ok, #{}}, Defaults).

-spec unknown_roles([atom()], [atom()]) -> ok | {error, {unknown_key, {lines, atom()}}}.
unknown_roles([], _Known) ->
    ok;
unknown_roles([Role | Rest], Known) ->
    case listed(Role, Known) of
        true -> unknown_roles(Rest, Known);
        false -> {error, {unknown_key, {lines, Role}}}
    end.

-spec missing_role([atom()], map()) -> ok | {error, {missing, {lines, atom()}}}.
missing_role([], _Lines) ->
    ok;
missing_role([Role | Rest], Lines) ->
    case maps:is_key(Role, Lines) of
        true -> missing_role(Rest, Lines);
        false -> {error, {missing, {lines, Role}}}
    end.

-spec bad_line([atom()], map()) -> ok | {error, {invalid_value, {lines, atom()}, term()}}.
bad_line([], _Lines) ->
    ok;
bad_line([Role | Rest], Lines) ->
    case maps:find(Role, Lines) of
        error ->
            bad_line(Rest, Lines);
        {ok, Line} ->
            case valid_line(Line) of
                true -> bad_line(Rest, Lines);
                false -> {error, {invalid_value, {lines, Role}, Line}}
            end
    end.

%% The shape of a line, from `gpio_exp_gpio:valid_line/1`.
-spec valid_line(term()) -> boolean().
valid_line(Line) ->
    gpio_exp_gpio:valid_line(Line).

%% The number of chained ICs: `1` unless given, positive; an explicit `chips => 1` is
%% the default and accepted on every IC, more than one only on a chainable IC.
-spec chips(map(), map()) -> {ok, pos_integer()} | {error, {invalid_value, chips, term()}}.
chips(Map, Defaults) ->
    case maps:find(chips, Map) of
        error ->
            {ok, 1};
        {ok, Chips} when is_integer(Chips), Chips > 0 ->
            case maps:get(chainable, Defaults) of
                true -> {ok, Chips};
                false when Chips =:= 1 -> {ok, Chips};
                false -> {error, {invalid_value, chips, Chips}}
            end;
        {ok, Chips} ->
            {error, {invalid_value, chips, Chips}}
    end.

-spec initial(
    {ok, term()},
    atom(),
    map(),
    module(),
    map(),
    undefined | 0..127,
    map(),
    pos_integer(),
    pos_integer()
) -> {ok, #expander{}} | {error, term()}.
initial({ok, Initial}, Name, Map, Module, _Defaults, Address, Lines, Chips, Pins) when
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
                        lines = Lines,
                        chips = Chips,
                        functions = #{},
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
initial({ok, Initial}, _Name, _Map, _Module, _Defaults, _Address, _Lines, _Chips, _Pins) ->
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
%% overrides; a family with variants adds one line per variant. `pins` and `transport`
%% are on every line, `chainable` says whether more than one chip is accepted, and the lines of a
%% GPIO-driven IC name its required `lines` and its `optional_lines`. `address` is on the
%% lines whose IC has a power-up address, `initial` on the lines whose IC cannot be read
%% back. `single_pin_drive` marks an IC that takes one pin per drive.
-spec registry() -> #{atom() => {module(), map()}}.
registry() ->
    #{
        pi4ioe5v6408 => {driver(pi4ioe5v6408), #{pins => 8, transport => i2c, chainable => false}},
        pca9554 => {
            driver(pca9554), #{pins => 8, address => 16#20, transport => i2c, chainable => false}
        },
        pca9554a => {
            driver(pca9554a), #{pins => 8, address => 16#38, transport => i2c, chainable => false}
        },
        pca9555 => {
            driver(pca9555), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        tca6408 => {
            driver(tca6408), #{pins => 8, address => 16#20, transport => i2c, chainable => false}
        },
        tca8418 => {
            driver(tca8418), #{pins => 18, address => 16#34, transport => i2c, chainable => false}
        },
        tca9535 => {
            driver(tca9535), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        tca9554 => {
            driver(tca9554), #{pins => 8, address => 16#20, transport => i2c, chainable => false}
        },
        tca9555 => {
            driver(tca9555), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        xl9555 => {
            driver(xl9555), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        pcf8574 => {
            driver(pcf8574),
            #{pins => 8, address => 16#20, initial => 16#FF, transport => i2c, chainable => false}
        },
        pcf8574a => {
            driver(pcf8574a),
            #{pins => 8, address => 16#38, initial => 16#FF, transport => i2c, chainable => false}
        },
        pcf8575 => {
            driver(pcf8575),
            #{
                pins => 16,
                address => 16#20,
                initial => 16#FFFF,
                transport => i2c,
                chainable => false
            }
        },
        mcp23008 => {
            driver(mcp23008), #{pins => 8, address => 16#20, transport => i2c, chainable => false}
        },
        mcp23017 => {
            driver(mcp23017), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        mcp23018 => {
            driver(mcp23018), #{pins => 16, address => 16#20, transport => i2c, chainable => false}
        },
        aw9523b => {
            driver(aw9523b), #{pins => 16, address => 16#58, transport => i2c, chainable => false}
        },
        ch32v003 => {
            driver(ch32v003),
            #{pins => 8, address => 16#24, initial => 16#00, transport => i2c, chainable => false}
        },
        ch422g => {
            driver(ch422g),
            #{pins => 12, address => 16#24, initial => 16#FFF, transport => i2c, chainable => false}
        },
        hc595 => {
            driver(hc595),
            #{
                pins => 8,
                transport => gpio,
                chainable => true,
                lines => [ser, srclk, rclk],
                optional_lines => [srclr, oe]
            }
        },
        hc164 => {
            driver(hc164),
            #{
                pins => 8,
                transport => gpio,
                chainable => false,
                lines => [data, clk],
                optional_lines => [clr]
            }
        },
        hc165 => {
            driver(hc165),
            #{
                pins => 8,
                transport => gpio,
                chainable => true,
                lines => [data, clk, load]
            }
        },
        hc4051 => {
            driver(hc4051),
            #{
                pins => 8,
                transport => gpio,
                chainable => false,
                single_pin_drive => true,
                lines => [s0, s1, s2, enable, common]
            }
        },
        hc4067 => {
            driver(hc4067),
            #{
                pins => 16,
                transport => gpio,
                chainable => false,
                single_pin_drive => true,
                lines => [s0, s1, s2, s3, enable, common]
            }
        },
        hc138 => {
            driver(hc138),
            #{
                pins => 8,
                transport => gpio,
                chainable => false,
                single_pin_drive => true,
                lines => [a, b, c]
            }
        }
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
driver(ch422g) -> gpio_exp_ch422g;
driver(hc595) -> gpio_exp_hc595;
driver(hc164) -> gpio_exp_hc164;
driver(hc165) -> gpio_exp_hc165;
driver(hc4051) -> gpio_exp_hc40xx;
driver(hc4067) -> gpio_exp_hc40xx;
driver(hc138) -> gpio_exp_hc138.
