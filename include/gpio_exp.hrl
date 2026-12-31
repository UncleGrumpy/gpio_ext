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

%% The defaults, the messages and the records that the modules of gpio_exp
%% share. Include it with `-include("gpio_exp.hrl")` from `src/` and from
%% `test/`. None of these records crosses the public API.

%% How long a call to a device waits for its answer, in milliseconds.
-define(CALL_TIMEOUT_MS, 5000).
%% How long stopping a device or a tree waits for it to terminate, in milliseconds.
-define(STOP_TIMEOUT_MS, 5000).
%% The time between two attempts to start a driver again, in milliseconds.
-define(DEFAULT_RETRY_MS, 5000).
%% The least time between two attempts to start a driver again, in milliseconds.
-define(MIN_RETRY_MS, 50).
%% How often, and how far apart, the bus owner tries to open a bus it owns.
-define(BUS_OPEN_TRIES, 5).
-define(BUS_OPEN_RETRY_MS, 20).
%% The message the supervisor callback of gpio_exp sends its starter when a
%% device's name is in use or the bus cannot be opened; see gpio_exp:init/1
%% and gpio_exp:start_link/1.
-define(START_FAILED(Pid, Id, Why), {start_failed, Pid, Id, Why}).

%% A validated expander, one per IC. `bus` is set when the tree starts, with the
%% handle of the one bus the configuration describes.
-record(expander, {
    name :: atom(),
    ic :: atom(),
    driver :: module(),
    address :: undefined | 0..127,
    lines = #{} :: #{atom() => term()},
    chips = 1 :: pos_integer(),
    functions = #{} :: map(),
    pins :: pos_integer(),
    initial = 0 :: non_neg_integer(),
    retry_ms = ?DEFAULT_RETRY_MS :: pos_integer(),
    optional = false :: boolean(),
    bus = undefined :: undefined | term()
}).

%% What gpio_exp_config:parse/1 returns.
-record(config, {
    %% The parameters of the bus the library opens, or the handle the caller gave.
    i2c = undefined :: undefined | map(),
    bus = undefined :: undefined | term(),
    gpio = undefined :: undefined | map(),
    expanders = [] :: [#expander{}]
}).

%% The state of one device: its record of the configuration, the driver module, and the
%% driver's own state, or the reason a driver that could not start failed with.
-record(device, {
    expander :: #expander{},
    driver :: module(),
    driver_state :: {ok, term()} | {error, term()}
}).
