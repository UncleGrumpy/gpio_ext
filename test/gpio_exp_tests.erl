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

-module(gpio_exp_tests).

-include_lib("eunit/include/eunit.hrl").
-include("gpio_exp.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec config_test_() -> [tuple()].
config_test_() ->
    gpio_exp_test:with_doubles([
        {"a wrong configuration is answered as the parser's error", fun(_State) ->
            {error, {unknown_key, listener}} =
                gpio_exp:start_link(#{listener => self()})
        end}
    ]).

-spec not_started_test_() -> [tuple()].
not_started_test_() ->
    gpio_exp_test:with_doubles([
        {"a request to a device that is not running answers an error", fun(_State) ->
            {error, not_started} = gpio_exp:read(nosuch, 0),
            {error, not_started} = gpio_exp:read(nosuch),
            {error, not_started} = gpio_exp:digital_read(nosuch, 0),
            {error, not_started} = gpio_exp:write(nosuch, 0, high),
            {error, not_started} = gpio_exp:write(nosuch, [high]),
            {error, not_started} = gpio_exp:get_direction(nosuch),
            {error, not_started} = gpio_exp:get_direction(nosuch, 0),
            {error, not_started} = gpio_exp:set_direction(nosuch, 0, input),
            {error, not_started} = gpio_exp:set_direction(nosuch, [input]),
            {error, not_started} = gpio_exp:get_pull(nosuch),
            {error, not_started} = gpio_exp:get_pull(nosuch, 0),
            {error, not_started} = gpio_exp:set_pin_pull(nosuch, 0, up),
            {error, not_started} = gpio_exp:set_pin_pull(nosuch, [up]),
            {error, not_started} = gpio_exp:get_active(nosuch),
            {error, not_started} = gpio_exp:get_active(nosuch, 0),
            {error, not_started} = gpio_exp:set_active(nosuch, 0, high),
            {error, not_started} = gpio_exp:set_active(nosuch, [high]),
            %% Stopping what is not running is ok.
            ok = gpio_exp:stop(nosuch)
        end},
        {"the reason of a child that failed to start is unwrapped", fun() ->
            Pid = self(),
            {already_started, Pid} = gpio_exp:child_failure({already_started, Pid}),
            {already_started, Pid} =
                gpio_exp:child_failure({{already_started, Pid}, some_record}),
            {already_started, Pid} =
                gpio_exp:child_failure({{already_started, Pid}, #{id => x}}),
            other = gpio_exp:child_failure(other)
        end}
    ]).

-spec tree_test_() -> [tuple()].
tree_test_() ->
    gpio_exp_test:with_doubles([
        {"start_link starts one device per expander, on one bus", fun(
            {Variant, Params}
        ) ->
            Bus = bus_of(Variant, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#03, <<16#00>>),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t1_io, address => 16#43},
                #{ic => ch32v003, name => t1_cam, address => 16#24}
            ],
            {ok, Supervisor} =
                gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            Names = names_of(Supervisor),
            ?assert(lists:member(t1_io, Names)),
            ?assert(lists:member(t1_cam, Names)),
            %% The PI4IOE5V6408's actual levels come from its registers.
            ok = i2c:set_reg(Bus, 16#43, 16#0F, <<2#1010>>),
            {ok, [low, high, low, high, low, low, low, low]} = gpio_exp:read(t1_io),
            %% The CH32V003 starts with unknown levels and reports them once driven.
            {ok, Unknown} = gpio_exp:read(t1_cam),
            [undefined, undefined, undefined, undefined, undefined, undefined, undefined, undefined] =
                Unknown,
            ok = gpio_exp:write(t1_cam, 4, high),
            {ok, high} = gpio_exp:read(t1_cam, 4),
            try
                %% The IC has no polarity register: the feature is unsupported.
                {error, unsupported} = gpio_exp:set_active(t1_io, 0, low),
                %% It does have pulls.
                ok = gpio_exp:set_pin_pull(t1_io, 0, up)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"the bus the caller opened is served but never closed", fun(
            {Variant, Params}
        ) ->
            Bus = bus_of(Variant, Params),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t2_io, address => 16#43},
                #{ic => ch32v003, name => t2_cam, address => 16#24}
            ],
            {ok, Supervisor} =
                gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:write(t2_cam, 0, high)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"an i2c handle the caller opened is served but never closed", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            Expanders = [#{ic => pi4ioe5v6408, name => t2b_io, address => 16#43}],
            ok = i2c:set_reg(Bus, 16#43, 16#03, <<16#00>>),
            {ok, Supervisor} =
                gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = i2c:set_reg(Bus, 16#43, 16#0F, <<2#1010>>),
                {ok, [low, high, low, high, low, low, low, low]} =
                    gpio_exp:read(t2b_io)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            {ok, 16#0A} = gpio_exp_i2c:read_reg(Bus, 16#43, 16#0F),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"a device that is absent at start fails the unlinked start", fun(
            {Variant, Params}
        ) ->
            Bus = bus_of(Variant, Params),
            %% The init write of the CH32V003 driver cannot reach the device.
            ok = i2c:set_error({Bus, 16#24, 16#02}, {error, nack}),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t3_io, address => 16#43},
                #{ic => ch32v003, name => t3_cam, address => 16#24}
            ],
            try
                {error, {start_failed, t3_cam, {unavailable, nack}}} =
                    gpio_exp:start(#{i2c => Bus, expanders => Expanders}),
                undefined = whereis(t3_cam),
                undefined = whereis(t3_io)
            after
                ok = i2c:clear_errors()
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"an optional device that is absent does not fail the start", fun(
            {Variant, Params}
        ) ->
            Bus = bus_of(Variant, Params),
            ok = i2c:set_error({Bus, 16#24, 16#02}, {error, nack}),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t4_io, address => 16#43},
                #{
                    ic => ch32v003,
                    name => t4_cam,
                    address => 16#24,
                    optional => true,
                    retry_ms => 50
                }
            ],
            {ok, [t4_io, t4_cam]} =
                gpio_exp:start(#{i2c => Bus, expanders => Expanders}),
            try
                {error, {unavailable, nack}} = gpio_exp:read(t4_cam, 0)
            after
                ok = gpio_exp:stop(t4_io),
                ok = gpio_exp:stop(t4_cam)
            end,
            ok = i2c:clear_errors(),
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"a crashed write-only device comes back unknown", fun({_Variant, Params}) ->
            Expanders = [#{ic => ch32v003, name => t5_cam, address => 16#24}],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                ok = gpio_exp:write(t5_cam, 4, high),
                Old = whereis(t5_cam),
                exit(Old, kill),
                {ok, New} = wait_restarted(t5_cam, Old, Supervisor),
                unknown = element(1, sys:get_state(New)),
                {ok, [
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined
                ]} =
                    gpio_exp:read(t5_cam)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"the death of the owner tears the tree down and frees the names", fun(
            {_Variant, Params}
        ) ->
            process_flag(trap_exit, true),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t6_io, address => 16#43},
                #{ic => ch32v003, name => t6_cam, address => 16#24}
            ],
            i2c:on_close(self()),
            Test = self(),
            Owner = spawn(fun() ->
                {ok, Sup} = gpio_exp:start_link(config(Expanders, Params)),
                Test ! {tree, Sup},
                receive
                    die -> ok
                end
            end),
            try
                %% start_link/1 is synchronous: once the starter answers, the names
                %% are registered and the devices answer.
                Sup =
                    receive
                        {tree, Tree} -> Tree
                    after 5000 ->
                        erlang:error(start_timeout)
                    end,
                Mons = [
                    erlang:monitor(process, P)
                 || P <- [whereis(t6_io), whereis(t6_cam), Sup]
                ],
                Owner ! die,
                ok = await_downs(Mons),
                ok = wait_bus_closed(),
                [] = i2c:opened()
            after
                process_flag(trap_exit, false),
                flush()
            end
        end},
        {"a pin beyond the IC's pins is refused before anything is written", fun(
            {_Variant, Params}
        ) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Writes = length(i2c:calls(write_bytes)),
                {error, {invalid_value, pin, 16}} = gpio_exp:write(t7_io, 16, high),
                {error, {invalid_value, pin, 8}} = gpio_exp:write(t7_cam, 8, high),
                Writes = length(i2c:calls(write_bytes))
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a negative pin is refused and establishes no shadow", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Old = whereis(t7_cam),
                Writes = length(i2c:calls(write_bytes)),
                {error, {invalid_value, pin, -1}} = gpio_exp:write(t7_cam, -1, high),
                {ok, [
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined
                ]} =
                    gpio_exp:read(t7_cam),
                Old = whereis(t7_cam),
                Writes = length(i2c:calls(write_bytes))
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a pin that is no integer is refused and kills nobody", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Old = whereis(t7_io),
                {error, {invalid_value, pin, x}} = gpio_exp:write(t7_io, x, high),
                Old = whereis(t7_io),
                {ok, _} = gpio_exp:read(t7_io)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"an all-pin list of the wrong length is refused as a whole", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                {error, {invalid_value, level, [1, 0]}} = gpio_exp:write(t7_cam, [1, 0]),
                Short = lists:duplicate(17, 0),
                {error, {invalid_value, level, Short}} = gpio_exp:write(t7_io, Short),
                {ok, [
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined
                ]} =
                    gpio_exp:read(t7_cam)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"an all-pin argument that is no list is refused", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                {error, {invalid_value, level, hi}} = gpio_exp:write(t7_io, hi),
                {error, {invalid_value, direction, outputs}} =
                    gpio_exp:set_direction(t7_io, outputs),
                {error, {invalid_value, level, [1 | 2]}} = gpio_exp:write(t7_io, [1 | 2])
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"an element outside the value set is refused", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Levels = [2 | lists:duplicate(15, 0)],
                {error, {invalid_value, level, 2}} = gpio_exp:write(t7_io, Levels),
                Directions = [output, sideways | lists:duplicate(14, input)],
                {error, {invalid_value, direction, sideways}} =
                    gpio_exp:set_direction(t7_io, Directions),
                Actives = [flip | lists:duplicate(15, high)],
                {error, {invalid_value, active, flip}} =
                    gpio_exp:set_active(t7_io, Actives),
                Pulls = [sideways | lists:duplicate(15, up)],
                {error, {invalid_value, pull, sideways}} = gpio_exp:set_pin_pull(t7_io, Pulls)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a wrong length is refused before a feature the IC lacks", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Pulls = lists:duplicate(9, up),
                {error, {invalid_value, pull, Pulls}} = gpio_exp:set_pin_pull(t7_cam, Pulls)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a valid all-pin write reaches every pin", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => pi4ioe5v6408, name => t7_io, address => 16#43},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Levels = [1, 0 | lists:duplicate(6, 1)],
                ok = gpio_exp:write(t7_io, Levels),
                {ok, [high, low, high, high, high, high, high, high]} = gpio_exp:read(t7_io)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a name that is no atom answers not_started and raises nothing", fun(
            {_Variant, Params}
        ) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                {error, not_started} = gpio_exp:read("t7_io", 0),
                {error, not_started} = gpio_exp:read(42, 0),
                {error, not_started} = gpio_exp:write("t7_io", 0, high),
                {ok, _} = gpio_exp:read(t7_io)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a fourth crash in five seconds takes the tree down",
            {timeout, 60, fun(
                {_Variant, Params}
            ) ->
                process_flag(trap_exit, true),
                Expanders = [
                    #{ic => mcp23017, name => t7_io, address => 16#20},
                    #{ic => ch32v003, name => t7_cam, address => 16#24}
                ],
                i2c:on_close(self()),
                {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
                Mons = [
                    erlang:monitor(process, P)
                 || P <- [whereis(t7_io), whereis(t7_cam), Supervisor]
                ],
                ok = crash_four_times(t7_io, whereis(t7_io), Supervisor),
                ok = await_downs(Mons),
                ok = wait_bus_closed(),
                receive
                    {'EXIT', Supervisor, _} -> ok
                after 0 ->
                    ok
                end,
                process_flag(trap_exit, false),
                flush()
            end}},
        {"a device stopped by name under a tree is restarted at once", fun({_Variant, Params}) ->
            Expanders = [
                #{ic => mcp23017, name => t7_io, address => 16#20},
                #{ic => ch32v003, name => t7_cam, address => 16#24}
            ],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                Old = whereis(t7_io),
                ok = gpio_exp:stop(t7_io),
                {ok, New} = wait_restarted(t7_io, Old, Supervisor),
                true = is_pid(New),
                {ok, _} = gpio_exp:read(t7_io)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a mixed tree opens both transports and stamps each expander with its own", fun(
            {_Variant, Params}
        ) ->
            gpio:reset(),
            gpio:on_close(self()),
            Expanders = [
                #{ic => ch32v003, name => t18_cam, address => 16#24},
                #{
                    ic => hc595,
                    name => t18_lamps,
                    lines => #{ser => 13, srclk => 12, rclk => 14}
                }
            ],
            try
                i2c:on_close(self()),
                {ok, Supervisor} = gpio_exp:start_link(#{
                    i2c => Params, gpio => #{}, expanders => Expanders
                }),
                try
                    ok = gpio_exp:write(t18_cam, 4, high),
                    {ok, high} = gpio_exp:read(t18_cam, 4),
                    %% The hc595 driver starts without srclr, so its shadow is unknown.
                    {ok, undefined} = gpio_exp:read(t18_lamps, 0),
                    [Gpio] = gpio:opened(),
                    [{_Bus, _, _}] = i2c:opened(),
                    %% The device record's expander carries the gpio handle.
                    {_, #device{expander = #expander{bus = Gpio}}} = sys:get_state(
                        whereis(t18_lamps)
                    )
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                ok = wait_bus_closed(),
                ok = wait_gpio_closed()
            after
                delete_gpio_table()
            end
        end}
    ]).

-spec every_call_test_() -> [tuple()].
every_call_test_() ->
    gpio_exp_test:with_doubles([
        {
            "every call of the API on " ++ atom_to_list(Ic) ++
                " answers its contract and kills no device",
            {timeout, 60, fun(
                {_Variant, Params}
            ) ->
                every_call(Ic, Params)
            end}
        }
     || Ic <- i2c_ics()
    ]).

-spec ic_list_test() -> ok.
ic_list_test() ->
    Ics = [
        aw9523b,
        ch32v003,
        ch422g,
        hc138,
        hc164,
        hc165,
        hc4051,
        hc4067,
        hc595,
        mcp23008,
        mcp23017,
        mcp23018,
        pca9554,
        pca9554a,
        pca9555,
        pcf8574,
        pcf8574a,
        pcf8575,
        pi4ioe5v6408,
        tca6408,
        tca8418,
        tca9554,
        tca9555,
        xl9555
    ],
    ?assertEqual(Ics, gpio_exp:ic_list()),
    ?assertEqual(lists:sort(Ics), gpio_exp:ic_list()).

-spec boards_test() -> ok.
boards_test() ->
    ?assertEqual([tab5, tlora_pager, waveshare_s3_cam], gpio_exp:boards()).

-spec digital_read_test_() -> [tuple()].
digital_read_test_() ->
    gpio_exp_test:with_doubles([
        {
            "digital_read answers 1 and 0 where read answers high and low, and undefined for a shadow",
            fun({_Variant, Params}) ->
                Bus = bus_of(default, Params),
                ok = i2c:set_reg(Bus, 16#43, 16#03, <<16#00>>),
                ok = i2c:set_reg(Bus, 16#43, 16#0F, <<2#00001010>>),
                Expanders = [
                    #{ic => pi4ioe5v6408, name => t8_io, address => 16#43},
                    #{ic => ch32v003, name => t8_cam, address => 16#24}
                ],
                {ok, Supervisor} =
                    gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
                try
                    {ok, high} = gpio_exp:read(t8_io, 1),
                    {ok, 1} = gpio_exp:digital_read(t8_io, 1),
                    {ok, low} = gpio_exp:read(t8_io, 0),
                    {ok, 0} = gpio_exp:digital_read(t8_io, 0),
                    {ok, high} = gpio_exp:read(t8_io, 3),
                    {ok, 1} = gpio_exp:digital_read(t8_io, 3),
                    {ok, low} = gpio_exp:read(t8_io, 2),
                    {ok, 0} = gpio_exp:digital_read(t8_io, 2),
                    {ok, undefined} = gpio_exp:read(t8_cam, 0),
                    {ok, undefined} = gpio_exp:digital_read(t8_cam, 0)
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                [{Bus, _, _}] = i2c:opened(),
                ok = gpio_exp_i2c:close(Bus)
            end
        },
        {
            "a non-integer pin is refused before the device is contacted, an out-of-range pin after",
            fun({_Variant, Params}) ->
                Bus = bus_of(default, Params),
                Expanders = [#{ic => pi4ioe5v6408, name => t8b_io, address => 16#43}],
                {ok, Supervisor} =
                    gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
                try
                    Calls = i2c:calls(),
                    {error, {invalid_value, pin, x}} = gpio_exp:digital_read(t8b_io, x),
                    {error, {invalid_value, pin, -1}} = gpio_exp:digital_read(t8b_io, -1),
                    Calls = i2c:calls(),
                    {error, {invalid_value, pin, 8}} = gpio_exp:digital_read(t8b_io, 8),
                    ?assert(length(i2c:calls()) > length(Calls))
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                [{Bus, _, _}] = i2c:opened(),
                ok = gpio_exp_i2c:close(Bus)
            end
        }
    ]).

-spec getters_test_() -> [tuple()].
getters_test_() ->
    gpio_exp_test:with_doubles([
        {"get_direction/2 answers the pin's element of get_direction/1's list", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#03, <<2#00001010>>),
            Expanders = [
                #{ic => pi4ioe5v6408, name => t9_io, address => 16#43},
                #{ic => pcf8574, name => t9_pcf}
            ],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                {ok, Dirs} = gpio_exp:get_direction(t9_io),
                [input, output, input, output, input, input, input, input] = Dirs,
                {ok, output} = gpio_exp:get_direction(t9_io, 1),
                {ok, input} = gpio_exp:get_direction(t9_io, 0),
                %% A write-only IC that has not been driven cannot know its directions.
                {ok, Unknown} = gpio_exp:get_direction(t9_pcf),
                [
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined,
                    undefined
                ] =
                    Unknown,
                {ok, undefined} = gpio_exp:get_direction(t9_pcf, 0),
                ok = gpio_exp:set_direction(t9_pcf, 0, output),
                {ok, output} = gpio_exp:get_direction(t9_pcf, 0),
                {ok, input} = gpio_exp:get_direction(t9_pcf, 1),
                {error, {invalid_value, pin, 8}} = gpio_exp:get_direction(t9_io, 8),
                {error, {invalid_value, pin, 12}} = gpio_exp:get_direction(t9_pcf, 12)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"get_pull/2 answers the pin's element of get_pull/1's list", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#0B, <<16#FF>>),
            ok = i2c:set_reg(Bus, 16#43, 16#0D, <<2#00001010>>),
            Expanders = [#{ic => pi4ioe5v6408, name => t10_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                {ok, Pulls} = gpio_exp:get_pull(t10_io),
                [down, up, down, up, down, down, down, down] = Pulls,
                {ok, up} = gpio_exp:get_pull(t10_io, 1),
                {ok, down} = gpio_exp:get_pull(t10_io, 0),
                {error, {invalid_value, pin, 8}} = gpio_exp:get_pull(t10_io, 8)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"get_active/2 answers the pin's element of get_active/1's list", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#20, 16#02, <<2#00001010>>),
            ok = i2c:set_reg(Bus, 16#20, 16#03, <<16#00>>),
            Expanders = [
                #{ic => mcp23017, name => t11_io, address => 16#20},
                #{ic => pi4ioe5v6408, name => t11_pi4, address => 16#43}
            ],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                {ok, Actives} = gpio_exp:get_active(t11_io),
                [
                    high,
                    low,
                    high,
                    low,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high,
                    high
                ] =
                    Actives,
                {ok, low} = gpio_exp:get_active(t11_io, 1),
                {ok, high} = gpio_exp:get_active(t11_io, 0),
                {error, {invalid_value, pin, 16}} = gpio_exp:get_active(t11_io, 16),
                {error, unsupported} = gpio_exp:get_active(t11_pi4),
                {error, unsupported} = gpio_exp:get_active(t11_pi4, 0)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end}
    ]).

-spec floating_test_() -> [tuple()].
floating_test_() ->
    gpio_exp_test:with_doubles([
        {"set_pin_pull/3 sends floating as none", fun({_Variant, Params}) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#0B, <<16#FF>>),
            ok = i2c:set_reg(Bus, 16#43, 16#0D, <<16#FF>>),
            Expanders = [#{ic => pi4ioe5v6408, name => t12_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:set_pin_pull(t12_io, 1, none),
                LogNone = i2c:calls(write_bytes),
                ok = i2c:set_reg(Bus, 16#43, 16#0B, <<16#FF>>),
                ok = i2c:set_reg(Bus, 16#43, 16#0D, <<16#FF>>),
                ok = gpio_exp:set_pin_pull(t12_io, 1, floating),
                LogFloating = lists:nthtail(length(LogNone), i2c:calls(write_bytes)),
                ?assertEqual(LogNone, LogFloating),
                {ok, none} = gpio_exp:get_pull(t12_io, 1),
                {ok, up} = gpio_exp:get_pull(t12_io, 0),
                {error, {invalid_value, pull, sideways}} =
                    gpio_exp:set_pin_pull(t12_io, 1, sideways)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"set_pin_pull/2 sends a floating entry as none", fun({_Variant, Params}) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#0B, <<16#FF>>),
            ok = i2c:set_reg(Bus, 16#43, 16#0D, <<16#FF>>),
            Expanders = [#{ic => pi4ioe5v6408, name => t13_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:set_pin_pull(t13_io, [up, none, up, up, up, up, up, up]),
                LogNone = i2c:calls(write_bytes),
                ok = i2c:set_reg(Bus, 16#43, 16#0B, <<16#FF>>),
                ok = i2c:set_reg(Bus, 16#43, 16#0D, <<16#FF>>),
                ok = gpio_exp:set_pin_pull(t13_io, [up, floating, up, up, up, up, up, up]),
                LogFloating = lists:nthtail(length(LogNone), i2c:calls(write_bytes)),
                ?assertEqual(LogNone, LogFloating),
                {ok, none} = gpio_exp:get_pull(t13_io, 1),
                {ok, up} = gpio_exp:get_pull(t13_io, 0),
                {error, {invalid_value, pull, sideways}} =
                    gpio_exp:set_pin_pull(t13_io, [up, sideways | lists:duplicate(6, up)])
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end}
    ]).

-spec active_test_() -> [tuple()].
active_test_() ->
    gpio_exp_test:with_doubles([
        {"set_active/3 sends inverted for low and normal for high", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#20, 16#02, <<16#00>>),
            ok = i2c:set_reg(Bus, 16#20, 16#03, <<16#00>>),
            Expanders = [#{ic => mcp23017, name => t14_io, address => 16#20}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:set_active(t14_io, 1, low),
                [[Bus, 16#20, 16#02, <<2, 0>>]] = i2c:calls(write_bytes),
                {ok, low} = gpio_exp:get_active(t14_io, 1),
                ok = gpio_exp:set_active(t14_io, 1, high),
                [
                    [Bus, 16#20, 16#02, <<2, 0>>],
                    [Bus, 16#20, 16#02, <<0, 0>>]
                ] = i2c:calls(write_bytes),
                {ok, high} = gpio_exp:get_active(t14_io, 1),
                {error, {invalid_value, active, normal}} =
                    gpio_exp:set_active(t14_io, 1, normal),
                {error, {invalid_value, active, top}} = gpio_exp:set_active(t14_io, 1, top)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"set_active/2 sets the inverted pins before the normal ones", fun(
            {_Variant, Params}
        ) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#20, 16#02, <<16#00>>),
            ok = i2c:set_reg(Bus, 16#20, 16#03, <<16#00>>),
            Expanders = [#{ic => mcp23017, name => t14b_io, address => 16#20}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:set_active(t14b_io, [high, low | lists:duplicate(14, high)]),
                [
                    [Bus, 16#20, 16#02, <<2, 0>>],
                    [Bus, 16#20, 16#02, <<2, 0>>]
                ] = i2c:calls(write_bytes)
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end}
    ]).

-spec values_test_() -> [tuple()].
values_test_() ->
    gpio_exp_test:with_doubles([
        {"write/3 takes high, low, 1 and 0 as levels", fun({_Variant, Params}) ->
            Expanders = [#{ic => pi4ioe5v6408, name => t15_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                ok = gpio_exp:write(t15_io, 1, high),
                {ok, high} = gpio_exp:read(t15_io, 1),
                ok = gpio_exp:write(t15_io, 2, low),
                {ok, low} = gpio_exp:read(t15_io, 2),
                ok = gpio_exp:write(t15_io, 3, 1),
                {ok, high} = gpio_exp:read(t15_io, 3),
                ok = gpio_exp:write(t15_io, 4, 0),
                {ok, low} = gpio_exp:read(t15_io, 4),
                {error, {invalid_value, level, top}} = gpio_exp:write(t15_io, 5, top),
                {error, {invalid_value, level, 2}} = gpio_exp:write(t15_io, 5, 2)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"write/2 drives the high group before the low group", fun({_Variant, Params}) ->
            Bus = bus_of(default, Params),
            ok = i2c:set_reg(Bus, 16#43, 16#03, <<16#00>>),
            ok = i2c:set_reg(Bus, 16#43, 16#05, <<16#00>>),
            ok = i2c:set_reg(Bus, 16#43, 16#07, <<16#FF>>),
            Expanders = [#{ic => pi4ioe5v6408, name => t16_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
            try
                ok = gpio_exp:write(t16_io, [1, 0 | lists:duplicate(6, 0)]),
                [[Bus, 16#43, 16#05, <<16#01>>] | _] = i2c:calls(write_bytes),
                {ok, [high, low, low, low, low, low, low, low]} = gpio_exp:read(t16_io),
                {error, {invalid_value, level, top}} =
                    gpio_exp:write(t16_io, [top | lists:duplicate(7, high)])
            after
                ok = gpio_exp:stop(Supervisor)
            end,
            [{Bus, _, _}] = i2c:opened(),
            ok = gpio_exp_i2c:close(Bus)
        end},
        {"set_direction refuses output_od with the direction key", fun(
            {_Variant, Params}
        ) ->
            Expanders = [#{ic => pi4ioe5v6408, name => t17_io, address => 16#43}],
            {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
            try
                {error, {invalid_value, direction, output_od}} =
                    gpio_exp:set_direction(t17_io, 0, output_od),
                {error, {invalid_value, direction, output_od}} =
                    gpio_exp:set_direction(t17_io, [output_od | lists:duplicate(7, input)])
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end}
    ]).

-spec function_test_() -> [tuple()].
function_test_() ->
    gpio_exp_test:with_doubles([
        {"function/1 answers the board's pin functions as a list pin 0 first", fun(
            {_Variant, Params}
        ) ->
            Expanders = [#{ic => ch32v003, name => f1_cam, address => 16#24}],
            {ok, Supervisor} = gpio_exp:start_link(
                #{i2c => Params, board => waveshare_s3_cam, expanders => Expanders}
            ),
            try
                {ok, Functions} = gpio_exp:function(f1_cam),
                ?assertEqual(
                    [
                        undefined,
                        undefined,
                        undefined,
                        undefined,
                        amp_enable,
                        undefined,
                        audio_power,
                        undefined
                    ],
                    Functions
                ),
                {ok, amp_enable} = gpio_exp:function(f1_cam, 4),
                {ok, audio_power} = gpio_exp:function(f1_cam, 6),
                {ok, undefined} = gpio_exp:function(f1_cam, 0)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"a pin wired to nothing answers none in the list, report/1 and function/2", fun(
            {_Variant, Params}
        ) ->
            Expanders = [
                #{ic => pi4ioe5v6408, name => f2_io, address => 16#43},
                #{ic => pi4ioe5v6408, name => f2_power, address => 16#44}
            ],
            {ok, Supervisor} = gpio_exp:start_link(
                #{i2c => Params, board => tab5, expanders => Expanders}
            ),
            try
                {ok, none} = gpio_exp:function(f2_io, 3),
                {ok, Functions} = gpio_exp:function(f2_io),
                ?assertEqual(none, lists:nth(4, Functions)),
                ?assertEqual(wifi_antenna_select, lists:nth(1, Functions)),
                {ok, headphone_detect} = gpio_exp:function(f2_io, 7),
                {ok, Report} = gpio_exp:report(f2_io),
                ?assertMatch(#{state := _, function := none}, maps:get(3, Report)),
                ?assertMatch(
                    #{state := _, function := wifi_antenna_select}, maps:get(0, Report)
                )
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"function/2 refuses a non-integer pin before the device and an out-of-range pin after",
            fun(
                {_Variant, Params}
            ) ->
                Expanders = [#{ic => pi4ioe5v6408, name => f3_io, address => 16#43}],
                {ok, Supervisor} = gpio_exp:start_link(config(Expanders, Params)),
                try
                    Calls = i2c:calls(),
                    {error, {invalid_value, pin, x}} = gpio_exp:function(f3_io, x),
                    {error, {invalid_value, pin, -1}} = gpio_exp:function(f3_io, -1),
                    Calls = i2c:calls(),
                    {error, {invalid_value, pin, 8}} = gpio_exp:function(f3_io, 8),
                    {ok, undefined} = gpio_exp:function(f3_io, 7)
                after
                    ok = gpio_exp:stop(Supervisor)
                end
            end},
        {"a custom pin function wins over the board map per pin", fun({_Variant, Params}) ->
            Expanders = [#{ic => ch32v003, name => f4_cam, address => 16#24}],
            {ok, Supervisor} = gpio_exp:start_link(#{
                i2c => Params,
                board => waveshare_s3_cam,
                pin_functions => #{{ch32v003, 16#24} => #{4 => custom_amp_enable}},
                expanders => Expanders
            }),
            try
                {ok, custom_amp_enable} = gpio_exp:function(f4_cam, 4),
                {ok, audio_power} = gpio_exp:function(f4_cam, 6)
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end}
    ]).

-spec report_test_() -> [tuple()].
report_test_() ->
    gpio_exp_test:with_doubles([
        {"report/1 answers a map keyed by pin with each pin's state and function", fun(
            {_Variant, Params}
        ) ->
            Expanders = [#{ic => ch32v003, name => r1_cam, address => 16#24}],
            {ok, Supervisor} = gpio_exp:start_link(
                #{i2c => Params, board => waveshare_s3_cam, expanders => Expanders}
            ),
            try
                {ok, Report} = gpio_exp:report(r1_cam),
                ?assertEqual(lists:seq(0, 7), lists:sort(maps:keys(Report))),
                ?assertMatch(#{state := _, function := amp_enable}, maps:get(4, Report)),
                ?assertMatch(#{state := _, function := audio_power}, maps:get(6, Report)),
                ?assertMatch(#{state := _, function := undefined}, maps:get(0, Report)),
                {ok, Levels} = gpio_exp:read(r1_cam),
                [
                    begin
                        State = maps:get(state, maps:get(Pin, Report)),
                        ?assertEqual(lists:nth(Pin + 1, Levels), State)
                    end
                 || Pin <- lists:seq(0, 7)
                ],
                ok
            after
                ok = gpio_exp:stop(Supervisor)
            end
        end},
        {"report/1 shows the shadow's levels of an hc595 driven once", fun() ->
            gpio:reset(),
            gpio:on_close(self()),
            Expanders = [
                #{
                    ic => hc595,
                    name => r3_lamps,
                    lines => #{ser => 13, srclk => 12, rclk => 14, srclr => 11}
                }
            ],
            try
                {ok, Supervisor} = gpio_exp:start_link(#{
                    gpio => #{}, expanders => Expanders
                }),
                try
                    ok = gpio_exp:write(r3_lamps, 3, high),
                    {ok, Report} = gpio_exp:report(r3_lamps),
                    ?assertEqual(lists:seq(0, 7), lists:sort(maps:keys(Report))),
                    [
                        ?assertMatch(
                            #{state := Expected, function := undefined},
                            maps:get(Pin, Report)
                        )
                     || Pin <- lists:seq(0, 7),
                        Expected <- [expected_level(Pin)]
                    ],
                    ok
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                ok = wait_gpio_closed()
            after
                delete_gpio_table()
            end
        end}
    ]).

-spec single_pin_test_() -> [tuple()].
single_pin_test_() ->
    [
        {"write/3 drives one channel of a multiplexer and write/2 is refused", fun() ->
            gpio:reset(),
            gpio:on_close(self()),
            try
                {ok, Supervisor} = gpio_exp:start_link(#{
                    gpio => #{},
                    expanders => [
                        #{
                            ic => hc4051,
                            name => mux,
                            lines => #{s0 => 13, s1 => 12, s2 => 11, enable => 10, common => 14}
                        }
                    ]
                }),
                try
                    ok = gpio_exp:write(mux, 3, high),
                    ?assertEqual(
                        {ok, [
                            undefined,
                            undefined,
                            undefined,
                            high,
                            undefined,
                            undefined,
                            undefined,
                            undefined
                        ]},
                        gpio_exp:read(mux)
                    ),
                    ?assertEqual({ok, output}, gpio_exp:get_direction(mux, 3)),
                    %% A whole-expander drive cannot happen one channel at a time.
                    Calls = gpio:calls(),
                    ?assertEqual(
                        {error, unsupported},
                        gpio_exp:write(mux, [low, low, low, low, low, low, low, low])
                    ),
                    ?assertEqual(Calls, gpio:calls()),
                    ?assertEqual(
                        {error, unsupported},
                        gpio_exp:set_direction(mux, [
                            input,
                            input,
                            input,
                            input,
                            input,
                            input,
                            input,
                            input
                        ])
                    ),
                    ?assertEqual(Calls, gpio:calls())
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                ok = wait_gpio_closed()
            after
                delete_gpio_table()
            end
        end},
        {"write/3 drives one low output of the decoder and write/2 is refused", fun() ->
            gpio:reset(),
            gpio:on_close(self()),
            try
                {ok, Supervisor} = gpio_exp:start_link(#{
                    gpio => #{},
                    expanders => [
                        #{ic => hc138, name => dec, lines => #{a => 13, b => 12, c => 11}}
                    ]
                }),
                try
                    ok = gpio_exp:write(dec, 3, low),
                    %% The 74HC138 truth table: one output low, the other seven high.
                    ?assertEqual(
                        {ok, [
                            high,
                            high,
                            high,
                            low,
                            high,
                            high,
                            high,
                            high
                        ]},
                        gpio_exp:read(dec)
                    ),
                    Calls = gpio:calls(),
                    ?assertEqual(
                        {error, unsupported},
                        gpio_exp:write(dec, [low, low, low, low, low, low, low, low])
                    ),
                    ?assertEqual(Calls, gpio:calls()),
                    ?assertEqual(
                        {error, unsupported},
                        gpio_exp:set_direction(dec, [
                            input,
                            input,
                            input,
                            input,
                            input,
                            input,
                            input,
                            input
                        ])
                    ),
                    ?assertEqual(Calls, gpio:calls())
                after
                    ok = gpio_exp:stop(Supervisor)
                end,
                ok = wait_gpio_closed()
            after
                delete_gpio_table()
            end
        end}
    ].

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% The configuration of a tree on the bus the library opens.
-spec config([map()], map()) -> map().
config(Expanders, Params) ->
    #{i2c => Params, expanders => Expanders}.

%% @private
%% The I2C-driven ICs, the ones these cases can start: an I2C-shaped configuration gives
%% each an address on a bus. The GPIO-driven ICs have their tree-level cases in the suites
%% of their drivers.
-spec i2c_ics() -> [atom()].
i2c_ics() ->
    [
        aw9523b,
        ch32v003,
        ch422g,
        mcp23008,
        mcp23017,
        mcp23018,
        pca9554,
        pca9554a,
        pca9555,
        pcf8574,
        pcf8574a,
        pcf8575,
        pi4ioe5v6408,
        tca6408,
        tca8418,
        tca9554,
        tca9555,
        xl9555
    ].

%% @private
%% Opens the bus of a variant, for the tests that seed the register file before the
%% tree starts.
-spec bus_of(atom(), map()) -> term().
bus_of(_Variant, Params) ->
    {ok, Bus} = gpio_exp_i2c:open(Params),
    Bus.

%% @private
%% The names of a supervisor's children.
-spec names_of(pid()) -> [atom()].
names_of(Supervisor) ->
    [Id || {Id, _Pid, _Type, _Modules} <- supervisor:which_children(Supervisor)].

%% @private
%% Waits for every monitor reference of the list to report its process gone, at most
%% five seconds each.
-spec await_downs([reference()]) -> ok.
await_downs([]) ->
    ok;
await_downs([Ref | Rest]) ->
    receive
        {'DOWN', Ref, process, _Pid, _Reason} ->
            await_downs(Rest)
    after 5000 ->
        erlang:error(stop_timeout)
    end.

%% @private
%% The level a report of the hc595 shows for a pin after pin 3 was driven high.
-spec expected_level(non_neg_integer()) -> high | low.
expected_level(3) ->
    high;
expected_level(_Pin) ->
    low.

%% @private
%% The pid a restart registered under `Name`: the old device's 'DOWN' proves the kill
%% reached the supervisor, and a call to the supervisor queues behind the exit signal
%% that starts the new device, so `whereis/1` is the new process once the call answers.
-spec wait_restarted(atom(), pid(), pid()) -> {ok, pid()}.
wait_restarted(Name, OldPid, Supervisor) ->
    Ref = erlang:monitor(process, OldPid),
    receive
        {'DOWN', Ref, process, OldPid, _Reason} -> ok
    after 5000 ->
        erlang:error(start_timeout)
    end,
    _ = supervisor:which_children(Supervisor),
    New = whereis(Name),
    true = is_pid(New) andalso New =/= OldPid,
    {ok, New}.

%% @private
%% Kills the device four times, each kill after the restart before it has registered:
%% the supervisor's three restarts in five seconds are spent on the fourth.
-spec crash_four_times(atom(), pid(), pid(), pos_integer()) -> ok.
%% The last kill is the one whose restart the supervisor refuses.
crash_four_times(_Name, OldPid, _Supervisor, 1) ->
    exit(OldPid, kill),
    ok;
crash_four_times(Name, OldPid, Supervisor, Left) ->
    exit(OldPid, kill),
    {ok, New} = wait_restarted(Name, OldPid, Supervisor),
    crash_four_times(Name, New, Supervisor, Left - 1).

%% @private
-spec crash_four_times(atom(), pid(), pid()) -> ok.
crash_four_times(Name, Pid, Supervisor) ->
    crash_four_times(Name, Pid, Supervisor, 4).

%% @private
-spec flush() -> ok.
flush() ->
    receive
        _ -> flush()
    after 0 ->
        ok
    end.

%% @private
%% Deletes the gpio double's table if the test made one.
-spec delete_gpio_table() -> ok.
delete_gpio_table() ->
    case ets:info(gpio_exp_gpio_double) of
        undefined -> ok;
        _ -> ets:delete(gpio_exp_gpio_double)
    end,
    ok.

%% @private
%% Waits for the close report of the I2C bus the tree owned.
-spec wait_bus_closed() -> ok.
wait_bus_closed() ->
    receive
        {i2c_closed, _} -> ok
    after 5000 -> erlang:error(stop_timeout)
    end.

%% @private
%% Waits for the close report of the gpio port the tree owned.
-spec wait_gpio_closed() -> ok.
wait_gpio_closed() ->
    receive
        {gpio_closed, _} -> ok
    after 5000 -> erlang:error(stop_timeout)
    end.

%% @private
%% Starts one expander of the IC on the bus the library opens and exercises every
%% public function on it once: each answer is one the contract allows, and the device
%% process is the same pid at the end as after the start.
-spec every_call(atom(), map()) -> ok.
every_call(Ic, Params) ->
    Bus = bus_of(default, Params),
    Address = default_address(Ic),
    Pins = pin_count(Ic),
    ok = seed_chip(Ic, Bus, Address),
    Name = list_to_atom("every_" ++ atom_to_list(Ic)),
    Expanders = [#{ic => Ic, name => Name, address => Address}],
    {ok, Supervisor} = gpio_exp:start_link(#{i2c => Bus, expanders => Expanders}),
    try
        Device = whereis(Name),
        true = is_pid(Device),
        {ok, Levels} = gpio_exp:read(Name),
        Pins = length(Levels),
        allowed_entries(Levels, [high, low, undefined]),
        {ok, Directions} = gpio_exp:get_direction(Name),
        Pins = length(Directions),
        allowed_entries(Directions, [input, output, undefined]),
        Pulls = gpio_exp:get_pull(Name),
        allowed_list(Pulls, Pins, [none, up, down, undefined]),
        Actives = gpio_exp:get_active(Name),
        allowed_list(Actives, Pins, [high, low, undefined]),
        ok = check_per_pin(Name, Pins, Levels, Directions, Pulls, Actives),
        ok = gpio_exp:write(Name, 0, high),
        {ok, _} = gpio_exp:read(Name, 0),
        ok = gpio_exp:set_direction(Name, 1, input),
        ok = gpio_exp:set_direction(Name, 1, output),
        allowed_ok_or_unsupported(gpio_exp:set_pin_pull(Name, 0, up)),
        allowed_ok_or_unsupported(gpio_exp:set_pin_pull(Name, 0, floating)),
        allowed_ok_or_unsupported(gpio_exp:set_active(Name, 0, low)),
        ok = gpio_exp:write(Name, lists:duplicate(Pins, high)),
        allowed_all_directions(Ic, Name, Pins),
        allowed_ok_or_unsupported(gpio_exp:set_pin_pull(Name, lists:duplicate(Pins, up))),
        allowed_ok_or_unsupported(gpio_exp:set_active(Name, lists:duplicate(Pins, low))),
        Device = whereis(Name),
        {ok, _} = gpio_exp:read(Name)
    after
        ok = gpio_exp:stop(Supervisor),
        ok = gpio_exp_i2c:close(Bus)
    end.

%% @private
%% A read answers `{ok, List}` with one entry per pin, or `{error, unsupported}` for
%% hardware the IC lacks.
-spec allowed_list({ok, [term()]} | {error, term()}, pos_integer(), [term()]) -> ok.
allowed_list({ok, List}, Pins, Allowed) ->
    Pins = length(List),
    allowed_entries(List, Allowed);
allowed_list({error, unsupported}, _Pins, _Allowed) ->
    ok;
allowed_list(Answer, _Pins, _Allowed) ->
    erlang:error({unexpected_answer, Answer}).

%% @private
%% Every entry of a list answer is one of the values the interface allows for it.
-spec allowed_entries([term()], [term()]) -> ok.
allowed_entries(List, Allowed) ->
    case [Value || Value <- List, not lists:member(Value, Allowed)] of
        [] -> ok;
        Bad -> erlang:error({unexpected_value, Bad})
    end.

%% @private
%% The per-pin getters answer the pin's element of the all-pin list, and digital_read
%% answers the level of read/2 as a bit.
-spec check_per_pin(atom(), pos_integer(), [term()], [term()], term(), term()) -> ok.
check_per_pin(Name, Pins, Levels, Directions, Pulls, Actives) ->
    lists:foreach(
        fun(Pin) ->
            Index = Pin + 1,
            {ok, Level} = gpio_exp:read(Name, Pin),
            Level = lists:nth(Index, Levels),
            {ok, Bit} = gpio_exp:digital_read(Name, Pin),
            Bit = bit_of(Level),
            {ok, Direction} = gpio_exp:get_direction(Name, Pin),
            Direction = lists:nth(Index, Directions),
            ok = check_per_pin_value(gpio_exp:get_pull(Name, Pin), Pulls, Index),
            ok = check_per_pin_value(gpio_exp:get_active(Name, Pin), Actives, Index)
        end,
        lists:seq(0, Pins - 1)
    ).

%% @private
-spec check_per_pin_value(
    {ok, term()} | {error, term()},
    {ok, [term()]} | {error, term()},
    pos_integer()
) -> ok.
check_per_pin_value({ok, Value}, {ok, List}, Index) ->
    Value = lists:nth(Index, List),
    ok;
check_per_pin_value({error, unsupported}, {error, unsupported}, _Index) ->
    ok;
check_per_pin_value(Answer, _List, _Index) ->
    erlang:error({unexpected_answer, Answer}).

%% @private
%% The level of a pin as the bit digital_read/2 answers for it.
-spec bit_of(high | low | undefined) -> 1 | 0 | undefined.
bit_of(high) ->
    1;
bit_of(low) ->
    0;
bit_of(undefined) ->
    undefined.

%% @private
%% A per-pin setter answers `ok`, or `{error, unsupported}` for hardware the IC lacks.
-spec allowed_ok_or_unsupported(ok | {error, term()}) -> ok.
allowed_ok_or_unsupported(ok) ->
    ok;
allowed_ok_or_unsupported({error, unsupported}) ->
    ok;
allowed_ok_or_unsupported(Answer) ->
    erlang:error({unexpected_answer, Answer}).

%% @private
%% An all-pin `set_direction/2` answers `ok` - except on the CH422G, whose pins 8 to
%% 11 are outputs only: its moduledoc says a list that names one answers
%% `{error, unsupported}`.
-spec allowed_all_directions(atom(), atom(), pos_integer()) -> ok.
allowed_all_directions(ch422g, Name, Pins) ->
    {error, unsupported} = gpio_exp:set_direction(Name, lists:duplicate(Pins, input)),
    ok;
allowed_all_directions(_Ic, Name, Pins) ->
    ok = gpio_exp:set_direction(Name, lists:duplicate(Pins, input)).

%% @private
%% The power-up address of an IC, one clause per line of the registry.
-spec default_address
    (pi4ioe5v6408) -> 16#43;
    (pca9554a) -> 16#38;
    (pcf8574a) -> 16#38;
    (aw9523b) -> 16#58;
    (ch32v003) -> 16#24;
    (ch422g) -> 16#24;
    (pca9554) -> 16#20;
    (pca9555) -> 16#20;
    (tca6408) -> 16#20;
    (tca8418) -> 16#34;
    (tca9554) -> 16#20;
    (tca9555) -> 16#20;
    (xl9555) -> 16#20;
    (pcf8574) -> 16#20;
    (pcf8575) -> 16#20;
    (mcp23008) -> 16#20;
    (mcp23017) -> 16#20;
    (mcp23018) -> 16#20.
default_address(pi4ioe5v6408) -> 16#43;
default_address(pca9554a) -> 16#38;
default_address(pcf8574a) -> 16#38;
default_address(aw9523b) -> 16#58;
default_address(ch32v003) -> 16#24;
default_address(ch422g) -> 16#24;
default_address(pca9554) -> 16#20;
default_address(pca9555) -> 16#20;
default_address(tca6408) -> 16#20;
default_address(tca8418) -> 16#34;
default_address(tca9554) -> 16#20;
default_address(tca9555) -> 16#20;
default_address(xl9555) -> 16#20;
default_address(pcf8574) -> 16#20;
default_address(pcf8575) -> 16#20;
default_address(mcp23008) -> 16#20;
default_address(mcp23017) -> 16#20;
default_address(mcp23018) -> 16#20.

%% @private
%% The pin count of an IC, one clause per line of the registry.
-spec pin_count
    (pca9555) -> 16;
    (tca9555) -> 16;
    (xl9555) -> 16;
    (pcf8575) -> 16;
    (mcp23017) -> 16;
    (mcp23018) -> 16;
    (aw9523b) -> 16;
    (tca8418) -> 18;
    (ch422g) -> 12;
    (pi4ioe5v6408) -> 8;
    (pca9554) -> 8;
    (pca9554a) -> 8;
    (tca6408) -> 8;
    (tca9554) -> 8;
    (pcf8574) -> 8;
    (pcf8574a) -> 8;
    (mcp23008) -> 8;
    (ch32v003) -> 8.
pin_count(pca9555) -> 16;
pin_count(tca9555) -> 16;
pin_count(xl9555) -> 16;
pin_count(pcf8575) -> 16;
pin_count(mcp23017) -> 16;
pin_count(mcp23018) -> 16;
pin_count(aw9523b) -> 16;
pin_count(tca8418) -> 18;
pin_count(ch422g) -> 12;
pin_count(pi4ioe5v6408) -> 8;
pin_count(pca9554) -> 8;
pin_count(pca9554a) -> 8;
pin_count(tca6408) -> 8;
pin_count(tca9554) -> 8;
pin_count(pcf8574) -> 8;
pin_count(pcf8574a) -> 8;
pin_count(mcp23008) -> 8;
pin_count(ch32v003) -> 8.

%% @private
%% Seeds what a driver's init/1 checks before the tree starts. The AW9523B's init
%% reads its ID register (16#10) and wants the chip id 16#23; the PI4IOE5V6408's init
%% reads its direction register and accepts any byte, so it needs no seed.
-spec seed_chip(atom(), term(), byte()) -> ok.
seed_chip(aw9523b, Bus, Address) ->
    ok = i2c:set_reg(Bus, Address, 16#10, <<16#23>>);
seed_chip(_Ic, _Bus, _Address) ->
    ok.
