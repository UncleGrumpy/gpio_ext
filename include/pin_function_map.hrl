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

%% The pin function maps of the boards gpio_exp knows, one macro per
%% board. A board's value is a map from expander identity to the functions of
%% its pins. An I2C expander is identified by `{IC, Address}`: the `ic` atom
%% and the 7-bit address the configuration starts it at. A GPIO-driven
%% expander has no address and is identified by its `name` atom. A pin's
%% value is the atom naming what the pin does on the board; the atom `none`
%% marks a pin the board wires to nothing; a pin no entry names is absent,
%% and every lookup answers `undefined` for it.
%%
%% Only boards that carry an expander with verified pin functions are here.
%% Only facts verified in the cited source are here. Polarity is marked in
%% the adjacent comment, not in the atom.
%%
%% An application includes this header with
%% `-include_lib("gpio_exp/include/pin_function_map.hrl")`, which
%% resolves through the code path into the installed dependency; the bare
%% `-include` form resolves only from this project's own directory.
%%
%% The `custom` board selects the map of `PIN_FUNCTIONS_CUSTOM` below. It is empty
%% until a custom board's map, in the same shape as the maps here, is put there;
%% the `pin_functions` configuration key is merged over it per pin, so the config
%% needs `pin_functions` only for overrides when this macro holds the board's map.

-define(PIN_FUNCTIONS_CUSTOM, #{}).

%% M5Stack Tab 5, two PI4IOE5V6408 at 0x43 and 0x44. Sources: the
%% M5Tab5-UserDemo factory firmware
%% (platforms/tab5/components/m5stack_tab5/m5stack_tab5.c, fetched
%% 2026-12-27) for every function; several level meanings were measured on
%% a Tab5 (2026-12).
-define(PIN_FUNCTIONS_TAB5, #{
    {pi4ioe5v6408, 16#43} =>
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
    {pi4ioe5v6408, 16#44} =>
        #{
            0 => c6_power,
            1 => none,
            2 => none,
            3 => usb_5v_power,
            4 => poweroff_pulse,
            %% active low
            5 => quick_charge_enable,
            6 => usb_c_detect,
            7 => charge_enable
        }
}).

%% LilyGO T-LoRa Pager, one XL9555 at 0x20. Source: the LilyGoLib hardware
%% notes (docs/hardware/lilygo-t-lora-pager.md, fetched 2026-12-27); pins 3
%% and 4 are also driven by pocketOS lib/hal.ex. Pins 8, 13 and 15 are named
%% by no source.
-define(PIN_FUNCTIONS_TLORA_PAGER, #{
    {xl9555, 16#20} =>
        #{
            0 => haptic_enable,
            1 => amp_enable,
            2 => kb_reset,
            3 => lora_power,
            4 => gnss_power,
            5 => nfc_power,
            %% the vendor page's display reset, marked "(No connect)"
            6 => none,
            7 => gnss_reset,
            9 => ext_ce,
            10 => kb_power,
            11 => ext_socket,
            12 => sd_detect,
            14 => sd_power
        }
}).

%% Waveshare ESP32-S3-CAM, one CH32V003 at 0x24. Only the two pins confirmed
%% on the board are named (bring-up notes, 2026-12): the vendor firmware's
%% own pin comments are copied from another board and are not trustworthy.
-define(PIN_FUNCTIONS_WAVESHARE_S3_CAM, #{
    {ch32v003, 16#24} =>
        #{
            4 => amp_enable,
            6 => audio_power
        }
}).
