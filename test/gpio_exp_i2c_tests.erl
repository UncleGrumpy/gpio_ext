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

-module(gpio_exp_i2c_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec open_test_() -> [tuple()].
open_test_() ->
    gpio_exp_test:with_doubles([
        {"open gives a bus handle of the variant", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"open refuses a use_nif that is no boolean", fun(_State) ->
            {error, {invalid_value, use_nif, yes}} =
                gpio_exp_i2c:open(#{
                    sda => 21, scl => 22, clock_speed_hz => 100000, use_nif => yes
                })
        end},
        {"an open error comes back under i2c_error", fun({_Variant, Params}) ->
            ok = i2c:set_open_result({error, ebusy}),
            {error, {i2c_error, ebusy}} = gpio_exp_i2c:open(Params)
        end},
        {"an open raise comes back under i2c_error as i2c_failed", fun({_Variant, Params}) ->
            ok = i2c:set_open_result({raise, error, badarg}),
            {error, {i2c_error, {i2c_failed, error, badarg}}} = gpio_exp_i2c:open(Params)
        end},
        {"a missing NIF variant comes back under i2c_error", fun({_Variant, Params}) ->
            ok = i2c:set_nif_available(false),
            {error, {i2c_error, {variant_unavailable, nif}}} =
                gpio_exp_i2c:open(Params#{use_nif => true})
        end}
    ]).

-spec read_reg_test_() -> [tuple()].
read_reg_test_() ->
    gpio_exp_test:with_doubles([
        {"read_reg answers the byte at the register", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_reg(Bus, 16#20, 16#00, <<16#AB>>),
            {ok, 16#AB} = gpio_exp_i2c:read_reg(Bus, 16#20, 16#00),
            [[Bus, 16#20, 16#00, 1]] = i2c:calls(read_bytes)
        end},
        {"a short read is an error under i2c_error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, 16#20, 16#00}, {ok, <<>>}),
            {error, {i2c_error, {short_read, 0, 1}}} =
                gpio_exp_i2c:read_regs(Bus, 16#20, 16#00, 1)
        end},
        {"a transport error comes back under i2c_error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, 16#20, 16#00}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_i2c:read_reg(Bus, 16#20, 16#00)
        end},
        {"a raised read comes back under i2c_error as i2c_failed", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, 16#20, 16#00}, {raise, error, badarg}),
            {error, {i2c_error, {i2c_failed, error, badarg}}} =
                gpio_exp_i2c:read_reg(Bus, 16#20, 16#00)
        end},
        {"a foreign read return comes back as bad_return under i2c_error", fun(
            {_Variant, Params}
        ) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, 16#20, 16#00}, {ok, not_a_binary}),
            {error, {i2c_error, {bad_return, read_bytes, {ok, not_a_binary}}}} =
                gpio_exp_i2c:read_reg(Bus, 16#20, 16#00)
        end},
        {"a call on a closed bus comes back under i2c_error", fun({Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = gpio_exp_i2c:close(Bus),
            Expected =
                case Variant of
                    port -> {error, {i2c_error, noproc}};
                    nif -> {error, {i2c_error, {i2c_failed, error, badarg}}}
                end,
            ?assertEqual(Expected, gpio_exp_i2c:read_reg(Bus, 16#20, 16#00))
        end}
    ]).

-spec write_bytes_test_() -> [tuple()].
write_bytes_test_() ->
    gpio_exp_test:with_doubles([
        {"a bare write of a byte is one write", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = gpio_exp_i2c:write_bytes(Bus, 16#24, 16#01),
            16#01 = i2c:reg(Bus, 16#24, 0),
            [[Bus, 16#24, <<16#01>>]] = i2c:calls(write_bytes)
        end},
        {"a transport write error comes back under i2c_error", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            ok = i2c:set_error({Bus, 16#24}, {error, nack}),
            {error, {i2c_error, nack}} = gpio_exp_i2c:write_bytes(Bus, 16#24, 16#01)
        end},
        {"an empty write is refused locally", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, empty_write} = gpio_exp_i2c:write_bytes(Bus, 16#24, <<>>),
            [] = i2c:calls(write_bytes)
        end}
    ]).

-spec validation_test_() -> [tuple()].
validation_test_() ->
    gpio_exp_test:with_doubles([
        {"open refuses a Params that is not a map", fun(_State) ->
            {error, {invalid_value, i2c, no_map}} = gpio_exp_i2c:open(no_map)
        end},
        {"read_regs refuses a count that is not a positive integer", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, {bad_count, 0}} =
                gpio_exp_i2c:read_regs(Bus, 16#20, 16#00, 0)
        end},
        {"read_bytes refuses a count that is not a positive integer", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, {bad_count, 0}} = gpio_exp_i2c:read_bytes(Bus, 16#24, 0)
        end},
        {"write_reg refuses Data that is neither a byte nor a binary", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, {bad_data, no_byte}} =
                gpio_exp_i2c:write_reg(Bus, 16#20, 16#00, no_byte)
        end},
        {"write_bytes refuses Data that is neither a byte nor a binary", fun({_Variant, Params}) ->
            {ok, Bus} = gpio_exp_i2c:open(Params),
            {error, {bad_data, no_byte}} =
                gpio_exp_i2c:write_bytes(Bus, 16#24, no_byte)
        end}
    ]).
