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

-module(gpio_exp).

-moduledoc """
The entry point of the library's image.

A library on AtomVM has no application of its own: the one `start/0` an image runs belongs
to the application that packs the library in. This module is the entry point of the
library's own image, so that Packbeam finds one.
""".
-export([start/0]).

-doc """
The entrypoint of the packed image; a library starts nothing and answers `ok`.
""".
-spec start() -> ok.
start() ->
    ok.
