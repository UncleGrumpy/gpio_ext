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

%% Holds every driver module of `src/` to the contract of `gpio_exp_driver`:
%% the behaviour declared, every callback exported, and `reads_back/0` answering.
%%
%% The driver modules are the ones `src/` holds that are not the modules of the
%% library itself, so a new driver is held by this test without the test changing.

-module(gpio_exp_driver_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

%% The modules of `src/` that are not drivers.
-define(LIB_MODULES, [
    gpio_exp,
    gpio_exp_boards,
    gpio_exp_bus,
    gpio_exp_config,
    gpio_exp_device,
    gpio_exp_driver,
    gpio_exp_gpio,
    gpio_exp_gpio_util,
    gpio_exp_i2c,
    gpio_exp_i2c_util
]).

-spec callbacks_test_() -> [tuple()].
callbacks_test_() ->
    [
        {"the contract of " ++ atom_to_list(Callback) ++ " is declared", fun() ->
            ?assert(lists:member({Callback, Arity}, callbacks()))
        end}
     || {Callback, Arity} <- [
            {init, 1},
            {reads_back, 0},
            {levels, 1},
            {driven, 1},
            {directions, 1},
            {pulls, 1},
            {polarity, 1},
            {drive, 3},
            {set_directions, 3},
            {set_pulls, 3},
            {set_polarity, 3}
        ]
    ].

-spec drivers_test_() -> [tuple()].
drivers_test_() ->
    [
        {"the driver " ++ atom_to_list(Module) ++ " implements the contract", fun() ->
            {module, Module} = code:ensure_loaded(Module),
            Exports = Module:module_info(exports),
            [
                begin
                    ?assert(
                        lists:member({Callback, Arity}, Exports),
                        atom_to_list(Module) ++ " lacks " ++ atom_to_list(Callback)
                    )
                end
             || {Callback, Arity} <- [
                    {init, 1},
                    {reads_back, 0},
                    {levels, 1},
                    {driven, 1},
                    {directions, 1},
                    {pulls, 1},
                    {polarity, 1},
                    {drive, 3},
                    {set_directions, 3},
                    {set_pulls, 3},
                    {set_polarity, 3}
                ]
            ],
            ?assert(is_boolean(Module:reads_back()))
        end}
     || Module <- driver_modules()
    ].

-spec check_test_() -> [tuple()].
check_test_() ->
    [
        {"the check of " ++ atom_to_list(Module) ++ " answers ok", fun() ->
            ok = gpio_exp_driver:check(Module)
        end}
     || Module <- driver_modules()
    ] ++
        [
            {"the check refuses a driver that lacks a callback", fun() ->
                {error, {bad_driver, lame_driver, [{set_polarity, 3}]}} =
                    gpio_exp_driver:check(lame_driver)
            end}
        ].

-spec driver_modules_test() -> ok.
driver_modules_test() ->
    ?assert(is_list(driver_modules())).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The callbacks the behaviour declares, read from the abstract code of its beam:
%% the `-callback` attributes are not in `module_info/1`.
-spec callbacks() -> [{atom(), arity()}].
callbacks() ->
    {ok, {_Module, [{abstract_code, {raw_abstract_v1, Forms}}]}} =
        beam_lib:chunks(gpio_exp_test:beam_path(gpio_exp_driver), [abstract_code]),
    lists:usort([
        {Name, Arity}
     || {attribute, _Anno, callback, {{Name, Arity}, _Spec}} <- Forms
    ]).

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
