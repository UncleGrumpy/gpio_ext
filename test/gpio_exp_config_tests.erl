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

-module(gpio_exp_config_tests).

-include_lib("eunit/include/eunit.hrl").
-include("gpio_exp.hrl").

%% The modules of `src/` that are not drivers.
-define(LIB_MODULES, [
    gpio_exp,
    gpio_exp_boards,
    gpio_exp_bus,
    gpio_exp_config,
    gpio_exp_device,
    gpio_exp_driver,
    gpio_exp_gpio,
    gpio_exp_i2c,
    gpio_exp_i2c_util
]).

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec parse_test_() -> [tuple()].
parse_test_() ->
    [
        {"a bus the caller opened parses into records", fun() ->
            {ok, #config{bus = Bus, expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [#{ic => xl9555, name => pager_io, address => 16#20}]
                }),
            Bus = self(),
            #expander{
                name = pager_io,
                ic = xl9555,
                driver = gpio_exp_pca9555,
                address = 16#20,
                pins = 16,
                initial = 0,
                optional = false
            } = Expander
        end},
        {"an i2c handle the caller opened parses into the bus field", fun() ->
            {ok, #config{bus = Bus, i2c = undefined, expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [#{ic => xl9555, name => pager_io, address => 16#20}]
                }),
            Bus = self(),
            #expander{name = pager_io, ic = xl9555} = Expander,
            Handle = {'$i2c', resource, make_ref()},
            {ok, #config{bus = Handle, i2c = undefined}} =
                gpio_exp_config:parse(#{
                    i2c => Handle,
                    expanders => [#{ic => xl9555, name => pager_io, address => 16#20}]
                })
        end},
        {"an i2c configuration parses into records", fun() ->
            I2c = #{scl => 32, sda => 31, clock_speed_hz => 100000},
            {ok, #config{i2c = I2c, expanders = [A, B]}} =
                gpio_exp_config:parse(#{
                    i2c => I2c,
                    expanders => [
                        #{ic => pi4ioe5v6408, name => tab5_io, address => 16#43},
                        #{ic => ch32v003, name => cam_io}
                    ]
                }),
            #expander{address = 16#43, pins = 8, driver = gpio_exp_pi4io} = A,
            #expander{address = 16#24, pins = 8, initial = 16#00} = B
        end},
        {"the expanders keep their order", fun() ->
            {ok, #config{expanders = [A, _B]}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [
                        #{ic => xl9555, name => first, address => 16#20},
                        #{ic => xl9555, name => second, address => 16#21}
                    ]
                }),
            first = A#expander.name
        end},
        {"retry_ms and optional are taken from the map", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [
                        #{
                            ic => xl9555,
                            name => e,
                            address => 16#20,
                            retry_ms => 100,
                            optional => true,
                            initial => 16#AB
                        }
                    ]
                }),
            100 = Expander#expander.retry_ms,
            true = Expander#expander.optional,
            16#AB = Expander#expander.initial
        end}
    ].

-spec defaults_test_() -> [tuple()].
defaults_test_() ->
    [
        {"an IC without a default address needs one", fun() ->
            {error, {missing, address}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => pi4ioe5v6408, name => e}]
                })
        end},
        {"the default address of an IC applies", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => tca9555, name => e}]
                }),
            16#20 = Expander#expander.address
        end},
        {"the address of the A variants defaults to theirs", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => pca9554a, name => e}]
                }),
            16#38 = Expander#expander.address
        end},
        {"the default initial of a write-only IC applies", fun() ->
            {ok, #config{expanders = [E1, E2]}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [
                        #{ic => pcf8574, name => e1},
                        #{ic => ch422g, name => e2}
                    ]
                }),
            16#FF = E1#expander.initial,
            8 = E1#expander.pins,
            16#FFF = E2#expander.initial,
            12 = E2#expander.pins
        end},
        {"an initial above the pin count is refused", fun() ->
            {error, {invalid_value, initial, 16#100}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [#{ic => ch32v003, name => e, initial => 16#100}]
                })
        end},
        {"the aw9523b defaults to the CoreS3 address", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => aw9523b, name => e}]
                }),
            16#58 = Expander#expander.address,
            gpio_exp_aw9523 = Expander#expander.driver
        end},
        {"the tca8418 defaults to its fixed address and has 18 pins", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => tca8418, name => e}]
                }),
            16#34 = Expander#expander.address,
            18 = Expander#expander.pins,
            gpio_exp_tca8418 = Expander#expander.driver
        end},
        {"the tca9535 defaults to the PCA9555 family address and has 16 pins", fun() ->
            {ok, #config{expanders = [Expander]}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => tca9535, name => e}]
                }),
            16#20 = Expander#expander.address,
            16 = Expander#expander.pins,
            gpio_exp_pca9555 = Expander#expander.driver
        end}
    ].

-spec errors_test_() -> [tuple()].
errors_test_() ->
    [
        {"the configuration has to be a map", fun() ->
            {error, {invalid_value, config, []}} = gpio_exp_config:parse([])
        end},
        {"an unknown top-level key is refused", fun() ->
            {error, {unknown_key, listener}} =
                gpio_exp_config:parse(#{
                    i2c => self(), listener => self(), expanders => [expander_ok()]
                })
        end},
        {"i2c is needed", fun() ->
            {error, {missing, {config, i2c}}} =
                gpio_exp_config:parse(#{expanders => [expander_ok()]})
        end},
        {"an i2c integer is refused", fun() ->
            {error, {invalid_value, i2c, 42}} =
                gpio_exp_config:parse(#{
                    i2c => 42, expanders => [expander_ok()]
                })
        end},
        {"an i2c tuple that is no bus resource is refused", fun() ->
            Ref = make_ref(),
            {error, {invalid_value, i2c, {a, b, c}}} =
                gpio_exp_config:parse(#{
                    i2c => {a, b, c}, expanders => [expander_ok()]
                }),
            {error, {invalid_value, i2c, {1, b, Ref}}} =
                gpio_exp_config:parse(#{
                    i2c => {1, b, Ref}, expanders => [expander_ok()]
                })
        end},
        {"expanders are needed", fun() ->
            {error, {missing, expanders}} = gpio_exp_config:parse(#{i2c => self()})
        end},
        {"expanders are a non-empty list", fun() ->
            {error, {invalid_value, expanders, []}} =
                gpio_exp_config:parse(#{i2c => self(), expanders => []})
        end},
        {"an expander has to be a map", fun() ->
            {error, {invalid_value, expander, x}} =
                gpio_exp_config:parse(#{i2c => self(), expanders => [x]})
        end},
        {"an unknown key of an expander is refused", fun() ->
            {error, {unknown_key, poll_ms}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [maps:merge(expander_ok(), #{poll_ms => 100})]
                })
        end},
        {"an ic the registry does not know is refused", fun() ->
            {error, {invalid_value, ic, pcf9974}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => pcf9974, name => e}]
                })
        end},
        {"an expander without an ic is refused", fun() ->
            {error, no_ic} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{name => e}]
                })
        end},
        {"a name is needed and has to be an atom", fun() ->
            {error, {invalid_value, name, 1}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => xl9555, name => 1, address => 16#20}]
                })
        end},
        {"an expander without a name is refused", fun() ->
            {error, no_name} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => xl9555, address => 16#20}]
                })
        end},
        {"two expanders with one name are refused", fun() ->
            {error, {duplicate_name, e}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [expander_ok(), expander_ok()]
                })
        end},
        {"an address out of range is refused", fun() ->
            {error, {invalid_value, address, 128}} =
                gpio_exp_config:parse(#{
                    i2c => self(), expanders => [#{ic => xl9555, name => e, address => 128}]
                })
        end},
        {"an optional that is no boolean is refused", fun() ->
            {error, {invalid_value, optional, yes}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [maps:merge(expander_ok(), #{optional => yes})]
                })
        end},
        {"a retry_ms below 50 is refused", fun() ->
            {error, {invalid_value, retry_ms, 49}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [maps:merge(expander_ok(), #{retry_ms => 49})]
                })
        end},
        {"a retry_ms that is no integer is refused", fun() ->
            {error, {invalid_value, retry_ms, soon}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [maps:merge(expander_ok(), #{retry_ms => soon})]
                })
        end},
        {"a retry_ms that is a float is refused", fun() ->
            {error, {invalid_value, retry_ms, 500.0}} =
                gpio_exp_config:parse(#{
                    i2c => self(),
                    expanders => [maps:merge(expander_ok(), #{retry_ms => 500.0})]
                })
        end},
        {"i2c without sda is refused", fun() ->
            {error, {missing, {i2c, sda}}} =
                gpio_exp_config:parse(#{
                    i2c => #{scl => 22}, expanders => [expander_ok()]
                })
        end},
        {"i2c with a scl that is no integer is refused", fun() ->
            {error, {invalid_value, {i2c, scl}, <<"22">>}} =
                gpio_exp_config:parse(#{
                    i2c => #{scl => <<"22">>, sda => 21},
                    expanders => [expander_ok()]
                })
        end},
        {"a use_nif that is no boolean is refused", fun() ->
            {error, {invalid_value, {i2c, use_nif}, yes}} =
                gpio_exp_config:parse(#{
                    i2c => #{scl => 22, sda => 21, use_nif => yes},
                    expanders => [expander_ok()]
                })
        end},
        {"i2c keys the library does not know are passed on", fun() ->
            {ok, #config{i2c = I2c}} =
                gpio_exp_config:parse(#{
                    i2c => #{scl => 22, sda => 21, whatever => 1},
                    expanders => [expander_ok()]
                }),
            1 = maps:get(whatever, I2c)
        end}
    ].

-spec drivers_test_() -> [tuple()].
drivers_test_() ->
    [
        {"the ICs are listed sorted", fun() ->
            Sorted = gpio_exp_config:ic_list(),
            ?assertEqual(Sorted, lists:sort(Sorted)),
            ?assert(lists:member(pi4ioe5v6408, Sorted)),
            ?assert(lists:member(ch422g, Sorted)),
            ?assertNot(lists:member(pcf9974, Sorted))
        end},
        {"every ic names its driver in the atoms chunk", fun() ->
            {ok, {_Module, [{atoms, Atoms}]}} =
                beam_lib:chunks(gpio_exp_test:beam_path(gpio_exp_config), [atoms]),
            Chunk = [Atom || {_Name, Atom} <- Atoms],
            Drivers = lists:usort([
                Driver
             || {_Ic, {Driver, _Defaults}} <- maps:to_list(registry_of())
            ]),
            ?assertNotEqual([], Drivers),
            ?assertEqual([], [Driver || Driver <- Drivers, not lists:member(Driver, Chunk)])
        end},
        {"every driver module of src/ is named by the registry", fun() ->
            Named = lists:usort([driver_of(Ic) || Ic <- gpio_exp_config:ic_list()]),
            ?assertEqual(lists:sort(driver_modules()), lists:sort(Named))
        end}
    ].

%% @private
%% One expander map that parses, for the error cases to hang other mistakes on.
-spec expander_ok() -> map().
expander_ok() ->
    #{ic => xl9555, name => e, address => 16#20}.

%% @private
%% The registry, through the exported face of the module: one driver per ic of
%% `ic_list/0`, as `parse/1` resolves them.
-spec registry_of() -> #{atom() => {module(), map()}}.
registry_of() ->
    maps:from_list([
        {Ic, {Driver, defaults_of(Ic)}}
     || Ic <- gpio_exp_config:ic_list(),
        Driver <- [driver_of(Ic)]
    ]).

%% @private
%% The driver module of an ic, the way parse/1 resolves it: an ic with a default
%% address parses without one.
-spec driver_of(atom()) -> module().
driver_of(Ic) ->
    Address =
        case Ic of
            pi4ioe5v6408 -> 16#43;
            ch422g -> 16#24;
            tca8418 -> 16#34;
            _ -> 16#20
        end,
    {ok, #config{expanders = [#expander{driver = Driver}]}} =
        gpio_exp_config:parse(#{
            i2c => self(), expanders => [#{ic => Ic, name => e, address => Address}]
        }),
    Driver.

%% @private
%% The defaults an ic got: parsed once without the keys that have defaults. The
%% PI4IOE5V6408 has no default address and is given the ADDR-low one.
-spec defaults_of(atom()) -> map().
defaults_of(Ic) ->
    Map =
        case Ic of
            pi4ioe5v6408 -> #{ic => Ic, name => e, address => 16#43};
            _ -> #{ic => Ic, name => e}
        end,
    {ok, #config{expanders = [#expander{address = Address, pins = Pins, initial = Initial}]}} =
        gpio_exp_config:parse(#{i2c => self(), expanders => [Map]}),
    Defaults0 =
        case Ic of
            pi4ioe5v6408 -> #{pins => Pins};
            _ -> #{pins => Pins, address => Address}
        end,
    case lists:member(Ic, [pcf8574, pcf8574a, pcf8575, ch32v003, ch422g]) of
        true -> Defaults0#{initial => Initial};
        false -> Defaults0
    end.

%% @private
%% Every module of `src/` that is not one of the library's own.
-spec driver_modules() -> [module()].
driver_modules() ->
    [
        Module
     || Path <- filelib:wildcard("src/gpio_exp_*.erl"),
        Module <- [list_to_atom(filename:rootname(filename:basename(Path)))],
        not lists:member(Module, ?LIB_MODULES)
    ].
