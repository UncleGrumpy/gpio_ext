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

-module(gpio_exp_boards_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec boards_test_() -> [tuple()].
boards_test_() ->
    [
        {"boards/0 lists the three boards with pin function maps, sorted", fun() ->
            Boards = gpio_exp_boards:boards(),
            ?assertEqual([tab5, tlora_pager, waveshare_s3_cam], Boards),
            ?assertEqual(lists:sort(Boards), Boards)
        end}
    ].

-spec tab5_test_() -> [tuple()].
tab5_test_() ->
    [
        {"tab5 maps its two PI4IOE5V6408 at 0x43 and 0x44", fun() ->
            {ok, Map} = gpio_exp_boards:map(tab5),
            ?assertEqual(
                lists:sort([{pi4ioe5v6408, 16#43}, {pi4ioe5v6408, 16#44}]),
                lists:sort(maps:keys(Map))
            )
        end},
        {"tab5 pins of the expander at 0x43", fun() ->
            {ok, Map} = gpio_exp_boards:map(tab5),
            ?assertEqual(
                #{
                    0 => wifi_antenna_select,
                    1 => amp_enable,
                    2 => ext_5v_power,
                    3 => none,
                    4 => lcd_reset,
                    5 => touch_reset,
                    6 => camera_reset,
                    7 => headphone_detect
                },
                maps:get({pi4ioe5v6408, 16#43}, Map)
            )
        end},
        {"tab5 power and charge pins of the expander at 0x44", fun() ->
            {ok, Map} = gpio_exp_boards:map(tab5),
            Pins = maps:get({pi4ioe5v6408, 16#44}, Map),
            ?assertEqual(c6_power, maps:get(0, Pins)),
            ?assertEqual(none, maps:get(1, Pins)),
            ?assertEqual(none, maps:get(2, Pins)),
            ?assertEqual(quick_charge_enable, maps:get(5, Pins)),
            ?assertEqual(charge_enable, maps:get(7, Pins))
        end}
    ].

-spec tlora_pager_test_() -> [tuple()].
tlora_pager_test_() ->
    [
        {"tlora_pager has one XL9555 at 0x20 and names pins 3, 6 and 14", fun() ->
            {ok, Map} = gpio_exp_boards:map(tlora_pager),
            ?assertEqual([{xl9555, 16#20}], maps:keys(Map)),
            Pins = maps:get({xl9555, 16#20}, Map),
            ?assertEqual(lora_power, maps:get(3, Pins)),
            ?assertEqual(none, maps:get(6, Pins)),
            ?assertEqual(sd_power, maps:get(14, Pins))
        end},
        {"tlora_pager leaves pins 8, 13 and 15 absent from the map", fun() ->
            {ok, Map} = gpio_exp_boards:map(tlora_pager),
            Pins = maps:get({xl9555, 16#20}, Map),
            ?assertNot(maps:is_key(8, Pins)),
            ?assertNot(maps:is_key(13, Pins)),
            ?assertNot(maps:is_key(15, Pins))
        end}
    ].

-spec waveshare_s3_cam_test_() -> [tuple()].
waveshare_s3_cam_test_() ->
    [
        {"waveshare_s3_cam has one CH32V003 at 0x24 naming exactly pins 4 and 6", fun() ->
            {ok, Map} = gpio_exp_boards:map(waveshare_s3_cam),
            ?assertEqual([{ch32v003, 16#24}], maps:keys(Map)),
            ?assertEqual(
                #{4 => amp_enable, 6 => audio_power},
                maps:get({ch32v003, 16#24}, Map)
            )
        end}
    ].

-spec custom_test_() -> [tuple()].
custom_test_() ->
    [
        {"the custom board answers the PIN_FUNCTIONS_CUSTOM map", fun() ->
            ?assertEqual({ok, #{}}, gpio_exp_boards:map(custom))
        end}
    ].

-spec unknown_test_() -> [tuple()].
unknown_test_() ->
    [
        {"an unknown board answers unknown_board", fun() ->
            ?assertEqual(
                {error, {unknown_board, no_such_board}},
                gpio_exp_boards:map(no_such_board)
            )
        end}
    ].
