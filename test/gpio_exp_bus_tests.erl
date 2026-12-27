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

-module(gpio_exp_bus_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec open_test_() -> [tuple()].
open_test_() ->
    gpio_exp_test:with_doubles([
        {"an owned bus is opened and closed on stop", fun({_Variant, Params}) ->
            {ok, Owner} = gpio_exp_bus:start_link({open, Params, self()}),
            {ok, Bus} = gpio_exp_bus:handle(Owner),
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_bus:stop(Owner),
            [] = i2c:opened()
        end},
        {"a bus that cannot be opened answers the error", fun({_Variant, Params}) ->
            %% The owner dies before the start handshake completes, and the exit it
            %% is linked with takes an untrapping caller down; the test traps exits,
            %% and drains the exit signal in case it arrives after the error answer.
            process_flag(trap_exit, true),
            BadParams = maps:remove(sda, Params),
            {error, {i2c_error, {i2c_failed, error, badarg}}} =
                gpio_exp_bus:start_link({open, BadParams, self()}),
            receive
                {'EXIT', _Pid, {i2c_error, {i2c_failed, error, badarg}}} -> ok
            after 0 ->
                ok
            end,
            process_flag(trap_exit, false)
        end},
        {"a busy bus is opened on a later try",
            {timeout, 10, fun({_Variant, Params}) ->
                %% The previous owner of the peripheral may still be closing it, so the
                %% open is retried: the first three opens fail, the fourth succeeds,
                %% whenever the retry loop of the bus owner gets there.
                ok = i2c:set_open_result({error, ebusy}, 3),
                {ok, Owner} = gpio_exp_bus:start_link({open, Params, self()}),
                4 = length(i2c:calls(open)),
                {ok, _Bus} = gpio_exp_bus:handle(Owner),
                ok = gpio_exp_bus:stop(Owner)
            end}},
        {"a bus that stays busy answers the error after five tries", fun(
            {_Variant, Params}
        ) ->
            process_flag(trap_exit, true),
            ok = i2c:set_open_result({error, ebusy}),
            {error, {i2c_error, ebusy}} = gpio_exp_bus:start_link({open, Params, self()}),
            5 = length(i2c:calls(open)),
            receive
                {'EXIT', _Pid, _Reason} -> ok
            after 0 ->
                ok
            end,
            ok = i2c:set_open_result(undefined),
            process_flag(trap_exit, false)
        end}
    ]).

-spec owner_test_() -> [tuple()].
owner_test_() ->
    gpio_exp_test:with_doubles([
        {"the death of the owner closes the bus", fun({_Variant, Params}) ->
            %% A process of the test stands in for the owner, so its death can be
            %% watched without taking the test down.
            Owner = spawn(fun() ->
                receive
                    die -> ok
                end
            end),
            {ok, BusOwner} = gpio_exp_bus:start_link({open, Params, Owner}),
            {ok, _Bus} = gpio_exp_bus:handle(BusOwner),
            Ref = erlang:monitor(process, BusOwner),
            Owner ! die,
            receive
                {'DOWN', Ref, process, BusOwner, _Reason} -> ok
            after 5000 ->
                erlang:error(stop_timeout)
            end,
            [] = i2c:opened(),
            exited(BusOwner)
        end}
    ]).

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Waits until a process is gone, then confirms the test process got no exit from
%% it (the bus owner is not linked to the test when it stops itself).
-spec exited(pid()) -> ok.
exited(Pid) ->
    Ref = erlang:monitor(process, Pid),
    receive
        {'DOWN', Ref, process, Pid, _Reason} -> ok
    after 5000 ->
        erlang:error(stop_timeout)
    end.
