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

-behaviour(supervisor).

%% AtomVM's supervisor module declares no callbacks for dialyzer to check.
-dialyzer(no_undefined_callbacks).

-include("gpio_exp.hrl").

-moduledoc """
The entry point of the library: one configuration map starts the I2C IO expanders of an AtomVM
board, and every call afterwards goes to a device by its name.

`start_link/1` takes a configuration map and starts one device state machine per expander it names,
under one supervisor linked to the caller; `start/1` starts the same tree unlinked. Each device is a
`gen_statem` of `m:gpio_exp_device`, registered under the plain name its map gives it, and owns the
driver module of its IC; the drivers are pure Erlang, and every transfer goes through the register
access of `m:gpio_exp_i2c`, over the `i2c` module the VM already has. The library adds no NIF of its
own. The caller talks to the devices only through this module: `write/3` and `read/2` drive and read
single pins, `digital_read/2` answers a pin's level as a number, `write/2`, `read/1`,
`get_direction/1`, `get_pull/1` and `get_active/1` answer for every pin at once, the matching
`set_direction/2,3`, `set_pin_pull/2,3` and `set_active/2,3` functions change directions, pulls and
polarity inversions, and `stop/1` stops a device or the whole tree.

## Naming

The function names follow AtomVM's `gpio` module: one name per verb or noun, with the expander's
`name` where `gpio` takes a handle. Arity 2 with a list is the whole expander and arity 3 is one
pin, except `read/2`, which takes `(Name, Pin)` as `gpio`'s `read/2` does. Levels are the atoms
`high` and `low` in answers and in the setters, while `write/2,3` also accept the integers `0` and
`1` of `gpio:set_level/3`. AtomVM's `gpio` offers interrupts, a hold function, deep sleep and
wakeup for a pin; no expander of the library offers them, so no function mirrors them.

## The expanders

One `ic` atom per line of the table selects the driver module of `m:gpio_exp_driver` and the IC's
defaults; `ic_list/0` lists the atoms sorted, and the registry of `m:gpio_exp_config` is what serves
them. The addresses are the ranges the IC's address pins span. The last column says whether the
IC's output state can be read back from the chip, or only lives in the driver's shadow:

| `ic` | ICs | Pins | Addresses | Read back |
| --- | --- | --- | --- | --- |
| `aw9523b` | Awinic AW9523B | 16 | `16#58..16#5B` | yes |
| `ch32v003` | WCH CH32V003 with Waveshare's expander firmware | 8 | `16#24`, fixed | no |
| `ch422g` | WCH CH422G | 12 | `16#24`, fixed | no |
| `hc138` | 74HC138 3-to-8 decoder | 8 | GPIO lines | no |
| `hc164` | 74HC164 8-bit shift register | 8 | GPIO lines | no |
| `hc165` | 74HC165 8-bit shift register | 8 | GPIO lines | inputs only |
| `hc4051` | 74HC4051 8-channel multiplexer | 8 | GPIO lines | inputs only |
| `hc4067` | 74HC4067 16-channel multiplexer | 16 | GPIO lines | inputs only |
| `hc595` | 74HC595 8-bit shift register | 8 | GPIO lines | no |
| `mcp23008` | Microchip MCP23008 | 8 | `16#20..16#27` | yes |
| `mcp23017` | Microchip MCP23017 | 16 | `16#20..16#27` | yes |
| `mcp23018` | Microchip MCP23018 | 16 | `16#20..16#27` | yes |
| `pca9554` | NXP PCA9554, TI TCA9554, TI TCA6408 | 8 | `16#20..16#27` | yes |
| `pca9554a` | NXP PCA9554A | 8 | `16#38..16#3F` | yes |
| `pca9555` | NXP PCA9555, TI TCA9555 | 16 | `16#20..16#27` | yes |
| `pcf8574` | NXP PCF8574 | 8 | `16#20..16#27` | no |
| `pcf8574a` | NXP PCF8574A | 8 | `16#38..16#3F` | no |
| `pcf8575` | NXP PCF8575 | 16 | `16#20..16#27` | no |
| `pi4ioe5v6408` | Diodes PI4IOE5V6408 | 8 | `16#43` or `16#44`, one ADDR pin | yes |
| `tca6408` | TI TCA6408 | 8 | `16#20..16#27` | yes |
| `tca8418` | TI TCA8418 keypad scan IC and GPIO expander | 18 | `16#34`, fixed | yes |
| `tca9535` | TI TCA9535 | 16 | `16#20..16#27` | yes |
| `tca9554` | TI TCA9554 | 8 | `16#20..16#27` | yes |
| `tca9555` | TI TCA9555 | 16 | `16#20..16#27` | yes |
| `xl9555` | Xinluda XL9555 | 16 | `16#20..16#27` | yes |

## The process model

`start_link/1` starts one supervisor, `one_for_one`, at most three restarts in five seconds, whose
children are the devices of the configuration: one permanent child per expander, restarted when it
crashes, everything else of the tree staying up. Both the I2C bus and the gpio port belong to a
transport owner of `m:gpio_exp_bus`, started by the supervisor's own callback, linked to it and
watching it, so the owner opens, serves and closes both the I2C bus and the gpio port, and what the
library opened is closed whatever way the tree ends. The library opens gpio and configures the
directions of the lines its expanders name; the gpio port is global and no per-pin ownership
exists, so a caller hands over nothing. A bus handle the configuration gave instead of `i2c`
parameters is served but never closed.

A restart runs the driver's `init/1` again: an IC that holds its output state is read back at once,
and an IC that cannot comes back in its `unknown` state until its first drive of the new run.

The state machine knows whether the driven levels of its IC are known. They are `tracked` once the
registers of an IC that holds its own output state have been read, and once the first drive of this
run has succeeded for one that cannot; while they are not, the device is in its `unknown` state.
Reading and driving work in both states, and a level the library cannot know answers `undefined` per
pin. A device whose driver has never started - the IC was absent at start - stays in its `unknown`
state, retries its driver every `retry_ms`, and answers `{error, {unavailable, Why}}` to every call
instead; `optional => true` keeps an absent IC from failing `start/1`, and changes nothing under
`start_link/1`.

> #### Note {: .info}
>
> For an IC whose output state cannot be read back, the first drive of every run bases its shadow
> on the `initial` bitmap of the configuration for every pin the drive does not name: set
> `initial` to the levels the board needs, and re-drive the pins that matter, after any restart.

## The configuration map

| Key | Type | Meaning |
| --- | --- | --- |
| `i2c` | map or `t:i2c_bus/0` | The parameters of the bus the library opens, or a bus the application opened, which the library keeps and never closes |
| `gpio` | map | The parameters of the `gpio` module, for GPIO-driven ICs; empty today |
| `board` | atom | A board whose pin functions `gpio_exp_boards` knows, or `custom` |
| `pin_functions` | map | Custom pin functions per expander identity, merged over the board's |
| `expanders` | non-empty list of maps | One expander per map, in start order |

The `i2c` key is required for an I2C expander, `gpio` is independent of it, and no other key is
accepted. A GPIO-driven expander needs `gpio`. The map of `i2c`:

| Key | Valid | Meaning |
| --- | --- | --- |
| `scl` | non-negative integer, required | The GPIO of the clock line |
| `sda` | non-negative integer, required | The GPIO of the data line |
| `clock_speed_hz` | positive integer | The bus speed |
| `use_nif` | boolean | ESP32: `true` opens the bus with the resource NIF, not the port driver |
| `send_timeout_ms` | positive integer or `infinity` | ESP32 NIF: the bound of each transfer, 500 ms unless given |

Every other key is passed on to the `i2c` module of the platform as given, `peripheral` on the ESP32
among them. An expander's map:

| Key | Default | Valid | Meaning |
| --- | --- | --- | --- |
| `ic` | required | an atom `ic_list/0` lists | Selects the driver module and the IC's defaults |
| `name` | required | atom | The registered name of the device, unique in the configuration |
| `address` | the IC's | `0..127` | The 7-bit I2C address; the PI4IOE5V6408 has no default, so its map names one; refused on a GPIO-driven IC |
| `lines` | required for a GPIO-driven IC | map of role to line | The GPIO lines of the IC's roles; refused on an I2C IC |
| `chips` | `1` | positive integer; more than 1 on a chainable IC only | The number of chained ICs; `pins` is that many times the IC's base count |
| `initial` | the IC's, else `0` | `0 .. 2^pins - 1` | What the first drive of an IC that cannot be read back writes for the pins it does not name; refused on a GPIO-driven IC |
| `optional` | `false` | boolean | An IC absent at start does not fail `start/1` |
| `retry_ms` | `5000` | integer, at least `50` | The time between two attempts to start the driver again |

The map of `board` and `pin_functions` goes from an expander identity to the functions of its pins:
an I2C expander is identified by `{Ic, Address}`, a GPIO-driven one by its `name`; a custom entry
wins over the board's per pin, a board entry naming no configured expander is ignored, and a custom
entry naming none is refused.

A wrong configuration starts nothing, and `start/1` and `start_link/1` answer the parser's error as
it is:

| Case | Error term |
| --- | --- |
| the configuration is not a map | `{invalid_value, config, Config}` |
| a key of either level is unknown | `{unknown_key, Key}` |
| an I2C expander without `i2c` | `{missing, {config, i2c}}` |
| a GPIO-driven expander without `gpio` | `{missing, gpio}` |
| `gpio` not a map | `{invalid_value, gpio, Value}` |
| a key of `gpio` | `{unknown_key, {gpio, Key}}` |
| `board` not an atom | `{invalid_value, board, Value}` |
| `board` neither one of the boards nor `custom` | `{unknown_board, Board}` |
| `pin_functions` not a map | `{invalid_value, pin_functions, Value}` |
| a key of `pin_functions` of the wrong shape | `{invalid_value, pin_functions, Key}` |
| a key of `pin_functions` naming no expander | `{unknown_expander, Key}` |
| a custom pin not a non-negative integer below the IC's pins | `{invalid_value, pin, Pin}` |
| a custom pin function not an atom | `{invalid_value, function, Value}` |
| `expanders` missing | `{missing, expanders}` |
| `expanders` not a non-empty list of maps | `{invalid_value, expanders, Value}` |
| an expander is not a map | `{invalid_value, expander, Value}` |
| `ic` absent from an expander | `no_ic` |
| `name` absent from an expander | `no_name` |
| two expanders with the same `name` | `{duplicate_name, Name}` |
| two expanders naming one line | `{duplicate_line, Line}` |
| `ic` not an atom of the registry | `{invalid_value, ic, Value}` |
| `name` not an atom | `{invalid_value, name, Value}` |
| `address` of the wrong type or range | `{invalid_value, address, Value}` |
| `address` absent and the IC has none | `{missing, address}` |
| `address` or `initial` given to a GPIO-driven IC | `{invalid_value, address, Value}`, `{invalid_value, initial, Value}` |
| `initial` out of the IC's range | `{invalid_value, initial, Value}` |
| `lines` given to an I2C IC, or not a map | `{invalid_value, lines, Value}` |
| a role of `lines` neither required nor optional | `{unknown_key, {lines, Role}}` |
| a required role of `lines` absent | `{missing, {lines, Role}}` |
| a line of the wrong shape | `{invalid_value, {lines, Role}, Value}` |
| `chips` not a positive integer, or more than 1 on a non-chainable IC | `{invalid_value, chips, Value}` |
| `optional` not a boolean | `{invalid_value, optional, Value}` |
| `retry_ms` below `50`, or not an integer | `{invalid_value, retry_ms, Value}` |
| `i2c` neither a parameter map nor a bus handle | `{invalid_value, i2c, Value}` |
| `scl` or `sda` missing | `{missing, {i2c, Key}}` |
| `scl`, `sda` or a wrong optional of the `i2c` map | `{invalid_value, {i2c, Key}, Value}` |

## An example

The M5Stack Tab5 carries two PI4IOE5V6408, at `16#43` for its peripherals and `16#44` for its power
switches, on the board's system bus, SDA on GPIO 31 and SCL on GPIO 32:

```erlang
{ok, Supervisor} = gpio_exp:start_link(#{
    i2c => #{scl => 32, sda => 31, clock_speed_hz => 100000},
    expanders => [
        #{ic => pi4ioe5v6408, name => tab5_io, address => 16#43},
        #{ic => pi4ioe5v6408, name => tab5_power, address => 16#44}
    ]
}),

%% Pin 0 of the power expander is the rail of the board's radio: raise it.
ok = gpio_exp:write(tab5_power, 0, high),
{ok, high} = gpio_exp:read(tab5_power, 0),

%% Pin 7 of the other expander reads the headphone jack: high once a jack is
%% plugged in, low while the pull-down of the pin has its way.
{ok, Headphones} = gpio_exp:read(tab5_io, 7),

%% The actual level of every pin, pin 0 first, and pin 0 of the other
%% expander as a number.
{ok, Levels} = gpio_exp:read(tab5_io),
{ok, Level0} = gpio_exp:digital_read(tab5_power, 0),

%% Only pin 0 of the power expander is an output after that drive.
{ok, [output, input, input, input, input, input, input, input]} =
    gpio_exp:get_direction(tab5_power),

%% Give pin 1 of the power expander a pull-up instead of its power-on pull-down,
%% and make pin 3 of the other one, unused on the board, an input.
ok = gpio_exp:set_pin_pull(tab5_power, 1, up),
ok = gpio_exp:set_direction(tab5_io, 3, input),

%% Stopping the supervisor stops the devices and closes the bus.
ok = gpio_exp:stop(Supervisor).
```

An IC whose output state cannot be read back is configured the same way. The Waveshare ESP32-S3-CAM
has a CH32V003 at `16#24`, `cam_ctl` here, on its own bus; the first drive gives every pin it does
not name its `initial` level, low unless the configuration says otherwise:

```erlang
ok = gpio_exp:write(cam_ctl, 4, high),
{error, unsupported} = gpio_exp:set_pin_pull(cam_ctl, 2, up).
```

## Pins

Pin numbers count from zero: pin `0` is the IC's first pin, whatever the silkscreen of the board
says. An answer for every pin is a list with one entry per pin, pin 0 first, so the length of the
list is the pin count of the IC. A level is `high` or `low`, or the atom `undefined` for a level the
library cannot know: the line of a pin whose driver the IC holds off, a pin of a write-only port
before the first drive of this run, a pin the IC cannot read at all. `digital_read/2` answers the
same level as the number `0` or `1`, and `undefined` where `read/2` does. A direction, a pull or an
active level the driver cannot know yet is `undefined` in its place as well.

Each state answer comes from the IC's registers where the IC can be read back, and from the
tracked state of the device where it cannot; where neither knows, the answer is `undefined`.

## Reports and pin functions

`report/1` answers the state and function of every pin of one expander as a map keyed by pin, pin
`0` to N - 1: each value is `#{state => S, function => F}`. It is a deliberate departure from the
library's list convention and the one summary answer that is a map. `state` is the pin's actual
level, the one `read/1` answers, `high`, `low` or `undefined` where the level cannot be known;
`function` is the pin's function on the board, `none` where the board wires the pin to nothing,
`undefined` where no pin function map names it. `function/1` and `function/2` answer the pin
functions alone, as a list pin `0` first and as one entry: configuration knowledge, not bus
state, so they answer while a driver has never started.

## Boards

The boards whose pin functions the library knows are `tab5`, `tlora_pager` and
`waveshare_s3_cam`, the atoms `boards/0` lists; the maps are in `include/pin_function_map.hrl`
of `m:gpio_exp_boards`. An application includes the header with
`-include_lib("gpio_exp/include/pin_function_map.hrl")`, which resolves through the code path
into the installed dependency; the bare `-include` form resolves only from this project's own
directory. The configuration's `board` key also accepts `custom` for a board the header does not
know: its map is the `PIN_FUNCTIONS_CUSTOM` macro of the same header, empty by default. Put the
board's map there in your build of the header to include a custom function map; the
`pin_functions` configuration key then only overrides its pins.

## Errors

| Term | From | Meaning |
| --- | --- | --- |
| `not_started` | every call by name | No device is registered under the name |
| `timeout` | every call | The device did not answer within five seconds |
| `{invalid_value, Key, Value}` | the API | A pin that is not a pin of the IC, a level other than `high`, `low`, `0` or `1`, a direction, pull or active level the API does not know, or a list of another length than the IC has pins or that is no list; `Value` is the term refused |
| `unsupported` | `write/2`, `get_pull/1,2`, `set_pin_pull/2,3`, `set_direction/2,3`, `get_active/1,2`, `set_active/2,3` | The IC has no pull hardware or no active-level register, no resistor for the pull named, no way to make the direction named, or takes one pin per drive |
| `{unavailable, Why}` | every call by name | The device is up and its driver has never started; it is being retried every `retry_ms` |
| `{i2c_error, Why}` | an I2C expander call | The I2C transfer failed; `Why` is the underlying cause `m:gpio_exp_i2c` documents |
| `{gpio_error, Why}` | a GPIO-driven expander call | A GPIO line operation failed; `Why` is the underlying cause `m:gpio_exp_gpio` documents |
| `{start_failed, Name, Why}` | `start/1`, `start_link/1` | A device was silent at start, or the bus could not be opened, `Name` then `bus`; everything started has been stopped again |
| `{already_started, Name, Pid}` | `start/1`, `start_link/1` | A name of the configuration is already registered |
| the configuration errors | `start/1`, `start_link/1` | The configuration is wrong; nothing was started |

## Platforms

The library talks I2C only through the built-in `i2c` module of AtomVM, one operation at a time, so
it runs wherever that module does, behind the same functions everywhere: on the ESP32 with the port
driver, or with the resource NIF when the `i2c` map has `use_nif => true`; on the Pico and on the
STM32 with the one implementation each of those platforms has. What remains to differ is what
`m:gpio_exp_i2c` documents.

The `i2c` module exists on AtomVM only. On the host, `rebar3 eunit` runs the drivers and the tree
against the stand-in `test/i2c.erl`, and no test reaches hardware.

## The entrypoint

`start/0` is the entrypoint Packbeam starts the packed image with: it answers `ok` and starts
nothing. A library has no application of its own; the application calls `start_link/1` from its own
`start/0`.
""".
-export([
    boards/0,
    digital_read/2,
    function/1,
    function/2,
    get_active/1,
    get_active/2,
    get_direction/1,
    get_direction/2,
    get_pull/1,
    get_pull/2,
    ic_list/0,
    init/1,
    read/1,
    read/2,
    report/1,
    set_active/2,
    set_active/3,
    set_direction/2,
    set_direction/3,
    set_pin_pull/2,
    set_pin_pull/3,
    start/0,
    start/1,
    start_link/1,
    stop/1,
    write/2,
    write/3
]).
-export_type([
    active/0,
    board/0,
    config/0,
    direction/0,
    expander_config/0,
    function_name/0,
    i2c_bus/0,
    i2c_config/0,
    ic/0,
    level/0,
    name/0,
    pin/0,
    pin_function_key/0,
    pin_function_map/0,
    pin_state/0,
    pull/0,
    report/0
]).

-doc """
The name a device is registered under.

It is the `name` of an expander's map: every call by name goes to the device registered under it,
and `stop/1` takes it for one device.
""".
-type name() :: atom().

-doc """
An `ic` of the registry of `m:gpio_exp_config`, as `ic_list/0` lists.

It is the `ic` of an expander's map and selects the driver module and the IC's defaults. The union
is what the registry serves; the configuration is validated at run time as well, and any other atom
is refused with `{error, {invalid_value, ic, Value}}` before anything starts.
""".
-type ic() :: gpio_exp_config:ic().

-doc """
A pin of the expander, counted from zero.

Pin `0` is the IC's first pin. A `pin()` that is not a non-negative integer, or that
is beyond the IC's pins, answers `{error, {invalid_value, pin, Pin}}` before anything
is written; `read/2` checks the pin against the answer the device gave it.
""".
-type pin() :: non_neg_integer().

-doc """
A pin level: `high` or `low`.

A level the library cannot know is the atom `undefined`, which is not in this type: it appears in
the answer of `read/2`, `read/1`, `digital_read/2`, where the IC cannot say.
""".
-type level() :: high | low.

-doc """
The level at which a pin counts as active: `high` or `low`.

`high` reads the pin as it is, `low` reads it inverted; `{error, unsupported}` where the IC has no
polarity register.
""".
-type active() :: high | low.

-doc """
The direction of a pin: `input` or `output`.

On a quasi-bidirectional IC, whose only strong drive is low, `output` means the pin is driven low.
""".
-type direction() :: input | output.

-doc """
The pull a pin has: `none`, a pull-`up` or a pull-`down`.

`floating` is accepted for `none` by the setters. `{error, unsupported}` where the IC has no pull
hardware, and for a pull its IC has no resistor for.
""".
-type pull() :: none | up | down.

-doc """
The parameters of the bus the library opens, as the top-level `i2c` of the configuration.

The value may also be a bus the application opened, which the library keeps and never closes.
`scl` and `sda` are required non-negative integers. `clock_speed_hz`, `use_nif` and
`send_timeout_ms` are checked when they are there; every other key is passed on to the `i2c` module
of the platform as given, `peripheral` on the ESP32 among them.
""".
-type i2c_config() ::
    #{
        scl := non_neg_integer(),
        sda := non_neg_integer(),
        clock_speed_hz => pos_integer(),
        use_nif => boolean(),
        send_timeout_ms => pos_integer() | infinity,
        atom() => term()
    }
    | i2c_bus().

-doc """
A bus `i2c:open/1` returned and the application still holds: the port of the
port-driver variant, the resource tuple of the NIF variant, or the pid of a bus
server. The library keeps such a bus and never closes it; closing it stays with
the application.
""".
-type i2c_bus() :: port() | {'$i2c', term(), reference()} | pid().

-doc """
One expander of the configuration, one per IC.

`ic` and `name` are required; `address` is required for an IC whose registry line has none - the
PI4IOE5V6408 - and defaults to the registry's address for the IC otherwise. `initial` must be below
`1 bsl pins` of the IC, and `retry_ms` at least `50`. The keys and their defaults are the table in
the module doc.
""".
-type expander_config() :: #{
    ic := ic(),
    name := name(),
    address => 0..127,
    lines => #{atom() => term()},
    chips => pos_integer(),
    initial => non_neg_integer(),
    optional => boolean(),
    retry_ms => pos_integer()
}.

-doc """
The configuration map `start/1` and `start_link/1` take.

The `i2c` key is required exactly when an expander is I2C-driven, and may be a parameter map or
a `t:i2c_bus/0`. `expanders` is the non-empty list of the expander maps, in start order.
""".
-type config() :: #{
    i2c => i2c_config(),
    gpio => map(),
    board => atom(),
    pin_functions => map(),
    expanders := [expander_config(), ...]
}.

-doc """
A board whose pin functions the library knows.

One of the boards `boards/0` lists: `tab5`, `tlora_pager` or `waveshare_s3_cam`.
""".
-type board() :: atom().

-doc """
The function of one pin on a board or in a custom pin function map.

A function name is an atom; `none` marks a pin wired to nothing and `undefined` answers a pin no
map names.
""".
-type function_name() :: atom().

-doc """
The state and function of one pin, as `report/1` answers it.

`state` is the pin's actual level, `high` or `low`, or `undefined` where the library cannot
know it; `function` is the pin's function on the board, `none` where the board wires the pin to
nothing, or `undefined` where no pin function map names it.
""".
-type pin_state() ::
    #{state := level() | undefined, function := function_name() | undefined}.

-doc """
The state and function of every pin of one expander, keyed by pin.

A map from pin number to `t:pin_state/0`, pin `0` to N - 1. It is the one summary answer that
is a map, not a list.
""".
-type report() :: #{pin() => pin_state()}.

-doc """
The identity of an expander in a pin function map.

An I2C expander is identified by its `t:ic/0` and 7-bit address, `{Ic, Address}`; a GPIO-driven
expander by its `t:name/0` atom.
""".
-type pin_function_key() :: {ic(), 0..127} | atom().

-doc """
The pin functions of the expanders of a board or a custom map.

A map from `t:pin_function_key/0` to a sparse map of pin number to function name; a pin absent
from a pin map answers `undefined`.
""".
-type pin_function_map() :: #{pin_function_key() => #{pin() => function_name()}}.

-doc """
The entrypoint of the packed image; a library starts nothing and answers `ok`.

Packbeam starts the entry module with `start/0`. An application calls `start_link/1` from its own
`start/0` instead, and the functions of this module from wherever its configuration is at hand.
""".
-spec start() -> ok.
start() ->
    ok.

-doc """
The ICs the library can start, sorted.

Each atom is a valid `ic` of an expander's map and names one line of the registry of
`m:gpio_exp_config`, which this function answers as it is. The atoms select the driver modules.
""".
-spec ic_list() -> [ic()].
ic_list() ->
    gpio_exp_config:ic_list().

-doc """
The boards whose pin functions the library knows, sorted.

Each is a valid `t:board/0` of a configuration map; `custom` is valid as well, for a board whose
map is supplied through `PIN_FUNCTIONS_CUSTOM` or `pin_functions`. A configuration naming any
other atom is refused with `{error, {unknown_board, Board}}` at start. The three boards are
`tab5`, `tlora_pager` and `waveshare_s3_cam`, and the list is what `m:gpio_exp_boards` holds.
""".
-spec boards() -> [board()].
boards() ->
    gpio_exp_boards:boards().

-doc """
Starts the tree of the configuration, unlinked and unsupervised.

One device per expander is started, registered under its `name`, on the bus or gpio port the
configuration describes; then every non-optional device must have answered the probe of its driven
levels, which costs no bus time on an IC that cannot be read back and one read on one that can. The
answer is `{ok, Names}`, the names in start order, an optional absent device included. A
non-optional device that does not answer makes it stop everything it started and answer
`{error, {start_failed, Name, Why}}`; a bus or gpio port that cannot be opened answers
`{error, {start_failed, bus, Why}}`, where `bus` names the transport whichever layer failed. A name
already in use answers `{error, {already_started, Name, Pid}}` and starts nothing, and a wrong
configuration starts nothing and answers the parser's error as it is.

The bus or gpio port the library opens belongs to a transport owner that watches the process that
called `start/1` and closes what it opened when that process terminates; the devices keep running
and answer bus errors until they are stopped with `stop/1`. For a tree that lives longer than its
starter, `start_link/1` is the way.
""".
-spec start(Config :: config()) -> {ok, [name()]} | {error, term()}.
start(Config) ->
    case gpio_exp_config:parse(Config) of
        {ok, Parsed} ->
            start_parsed(Parsed);
        {error, _} = Error ->
            Error
    end.

-doc """
Starts the tree of the configuration under one supervisor linked to the caller.

The devices are the ones `start/1` starts, as permanent children of the supervisor it answers,
`{ok, Supervisor}`. A device that crashes is restarted, everything else of the tree staying up; a
device whose driver cannot start is left running, answers `{error, {unavailable, Why}}` to every
call and retries its driver every `retry_ms`, so `optional => true` does not change this call: the
tree always comes up. The bus and gpio port the library opens belong to a transport owner of the
tree, so they close when the supervisor stops, and the tree is torn down when the process that owns
it dies.

A wrong configuration starts nothing and answers the parser's error as it is, a name already in use
answers `{error, {already_started, Name, Pid}}` before anything starts, and a bus or gpio port that
cannot be opened stops the supervisor and answers `{error, {start_failed, bus, Why}}`, where `bus`
names the transport whichever layer failed. A caller that traps no
exits survives every one of these; only a name another process registers while the start runs can
take such a caller down, in the supervisor's own start, answered as `{error, {start_failed, Name,
{already_started, Pid}}}`.
""".
-spec start_link(Config :: config()) -> {ok, pid()} | {error, term()}.
start_link(Config) ->
    case gpio_exp_config:parse(Config) of
        {ok, Parsed} ->
            start_link_parsed(Parsed);
        {error, _} = Error ->
            Error
    end.

-doc """
Stops one device by name, or the tree by the pid `start_link/1` returned.

A device stopped by name that runs under a tree is restarted by its supervisor at once; a device of
the unlinked tree is stopped for good. Stopping the supervisor stops its devices with it, and the
transport owner then closes the bus or gpio port the tree opened - and never a bus handle the
caller handed over. Stopping what is not running answers `ok`; a stop that does not finish within
five seconds answers `{error, timeout}`, and a `Ref` of another shape `{error, badarg}`.
""".
-spec stop(Ref :: name() | pid()) -> ok | {error, term()}.
stop(Ref) when is_atom(Ref) ->
    stop_one(Ref);
stop(Pid) when is_pid(Pid) ->
    stop_supervisor(Pid);
stop(_Ref) ->
    {error, badarg}.

-doc """
Reads the actual level of one pin: the level the line has, driven or not.

Arity 2 with `(Name, Pin)` is the one-pin form, as in AtomVM's `gpio`; `read/1` answers for every
pin of the expander at once. The answer comes from the IC's input register where the IC can be
read, and from the
tracked state where it cannot. `{ok, high}` or `{ok, low}` is the level of the pin; `{ok,
undefined}` where the level cannot be known: an output whose driver the IC holds off, a pin of a
write-only port, a pin the IC cannot read at all. A `Pin` that is not a non-negative integer is
refused with `{error, {invalid_value, pin, Pin}}` before the device is contacted, and one beyond
the IC's pins is refused with the same term after the device answers. `{error, not_started}` when
no device is registered under `Name`, `{error, timeout}` when it does not answer within five
seconds, `{error, {unavailable, Why}}` while its driver has never started, and the transport
error otherwise: `{error, {i2c_error, Why}}` or `{error, {gpio_error, Why}}`.
""".
-spec read(Name :: name(), Pin :: pin()) -> {ok, level() | undefined} | {error, term()}.
read(Name, Pin) ->
    case call(Name, levels, Pin) of
        {ok, L} -> {ok, of_state(L)};
        Error -> Error
    end.

-doc """
Reads the actual level of every pin, pin 0 first.

Arity 1 is the whole expander. The answers come from the IC's input register where the IC can be
read, and from the tracked state where it cannot: `{ok, Levels}` with one entry per pin, pin 0
first, `high` or `low`, and `undefined` where the level cannot be known. The errors are `read/2`'s.
""".
-spec read(Name :: name()) -> {ok, [level() | undefined]} | {error, term()}.
read(Name) ->
    case call(Name, levels) of
        {ok, Levels} -> {ok, [of_state(L) || L <- Levels]};
        Error -> Error
    end.

-doc """
Reads the actual level of one pin as a number: `0` for low, `1` for high.

Arity 2 is one pin, as AtomVM's `gpio:digital_read/2` takes it. The same answer as `read/2`, as a
number: the answer comes
from the IC where the IC can be read and from the tracked state where it cannot, `{ok, 1}` where
`read/2` answers `{ok, high}`, `{ok, 0}` where it answers `{ok, low}`, and `{ok, undefined}` where
`read/2` would answer `{ok, undefined}`. The pin is checked as `read/2` checks it, and the errors
are `read/2`'s.
""".
-spec digital_read(Name :: name(), Pin :: pin()) -> {ok, 0 | 1 | undefined} | {error, term()}.
digital_read(Name, Pin) ->
    case call(Name, levels, Pin) of
        {ok, L} -> {ok, of_bit(L)};
        Error -> Error
    end.

-doc """
Drives one pin to `Level` and makes it an output.

Arity 3 is one pin. `Level` is `high`, `low`, `0` or `1`, exactly the union of AtomVM's
`gpio:set_level/3`; anything else answers `{error, {invalid_value, level, Level}}` before the device
is contacted. The IC's output state is written before the pin is made an output, so the pin does not
glitch on the way: for an IC whose output state the chip holds, only this pin's bits change; for one
that cannot be read back, the whole register is written from the driver's shadow, which starts at
the `initial` bitmap of the configuration. A `Pin` that is not a pin of the IC answers `{error,
{invalid_value, pin, Pin}}`, before anything is written as well; the errors are `read/2`'s
otherwise.
""".
-spec write(Name :: name(), Pin :: pin(), Level :: level() | 0 | 1) -> ok | {error, term()}.
write(Name, Pin, Level) ->
    case is_write_level(Level) of
        true ->
            pin_call(Name, Pin, {drive, [Pin], to_bit(Level)});
        false ->
            {error, {invalid_value, level, Level}}
    end.

-doc """
Drives a level to every pin of `Levels` and makes each of them an output.

Arity 2 with a list is the whole expander. The list is pin 0 first: its first entry is the level of
pin 0, its second the level of pin 1, and so on. `Levels` has one entry per pin, each `high`, `low`,
`0` or `1`, the union of AtomVM's `gpio:set_level/3`: a term that is not a list, or a list of
another length than the IC has pins, answers `{error, {invalid_value, level, Levels}}`, and an entry
that is none of them answers `{error, {invalid_value, level, Entry}}` - both before anything is
written. On an IC that takes one pin per drive - the 74HC138 and the two multiplexers,
`gpio_exp_config:single_pin_drive/1` - the call answers `{error, unsupported}` before any pin is
driven, because a whole-expander drive cannot happen one channel at a time; drive the pins one by
one with `write/3`. The pins driven high are driven first, then the ones driven low, each group in
the one order `write/3` drives in. The errors are `write/3`'s.
""".
-spec write(Name :: name(), Levels :: [level() | 0 | 1]) -> ok | {error, term()}.
write(Name, Levels) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case check_list(Levels, level, fun is_write_level/1, Pins) of
                ok ->
                    case ic_of(Name) of
                        {ok, Ic} ->
                            case gpio_exp_config:single_pin_drive(Ic) of
                                true ->
                                    {error, unsupported};
                                false ->
                                    write_groups(Name, split_levels([to_bit(L) || L <- Levels]))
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

-spec write_groups(name(), {[pin()], [pin()]}) -> ok | {error, term()}.
write_groups(Name, {High, Low}) ->
    case call(Name, {drive, High, 1}) of
        ok -> call(Name, {drive, Low, 0});
        {error, _} = Error -> Error
    end.

-doc """
Reads the direction of every pin, pin 0 first.

Arity 1 is the whole expander. The answers come from the IC's direction registers where the IC can
be read, and from the tracked state where it cannot: `{ok, Directions}` with one `input` or `output`
per pin; `undefined` where the direction cannot be known yet, before the first drive of this run on
a write-only IC. On a quasi-bidirectional IC the direction is derived from its shadow. The errors
are `read/2`'s.
""".
-spec get_direction(Name :: name()) -> {ok, [direction() | undefined]} | {error, term()}.
get_direction(Name) ->
    case call(Name, directions) of
        {ok, Directions} -> {ok, [of_direction(D) || D <- Directions]};
        Error -> Error
    end.

-doc """
Reads the direction of one pin.

Arity 2 is one pin. The answer comes from the IC's direction register where the IC can be read, and
from the tracked state where it cannot: `{ok, input}`, `{ok, output}`, or `{ok, undefined}` where
the direction cannot be known yet. The pin is checked as `read/2` checks it; the errors are
`read/2`'s.
""".
-spec get_direction(Name :: name(), Pin :: pin()) ->
    {ok, direction() | undefined} | {error, term()}.
get_direction(Name, Pin) ->
    case call(Name, directions, Pin) of
        {ok, D} -> {ok, of_direction(D)};
        Error -> Error
    end.

-doc """
Makes one pin an input or an output.

Arity 3 is one pin. Making a pin an output does not choose its level: the pin is left at whatever
its latch or shadow holds until `write/3` drives it, and `read/2` answers `undefined` where the
level
cannot be known. On a quasi-bidirectional IC, whose only strong drive is low, `output` means the pin
is driven low. `output_od` of AtomVM's `gpio:set_direction/3` has no corollary here - no expander
of the library has an open-drain output - and is refused with `{error, {invalid_value, direction,
Direction}}` like any other `Direction`, before the device is contacted; a `Pin` that is not a pin
of the IC answers `{error, {invalid_value, pin, Pin}}`, before anything is written as well; `{error,
unsupported}` where the IC cannot make the direction named - the CH422G's pins 8..11 are outputs
only.
""".
-spec set_direction(Name :: name(), Pin :: pin(), Direction :: direction()) ->
    ok | {error, term()}.
set_direction(Name, Pin, Direction) when Direction =:= input; Direction =:= output ->
    pin_call(Name, Pin, {set_directions, [Pin], Direction});
set_direction(_Name, _Pin, Direction) ->
    {error, {invalid_value, direction, Direction}}.

-doc """
Makes every pin an input or an output, pin 0 first.

Arity 2 with a list is the whole expander. The list is pin 0 first, one direction per pin, each
`input` or `output`: a term that is not a list, or a list of another length than the IC has pins,
answers `{error, {invalid_value, direction, Directions}}`, and an entry that is neither answers
`{error, {invalid_value, direction, Entry}}` - both before anything is written. On an IC that takes
one pin per drive - the 74HC138 and the two multiplexers, `gpio_exp_config:single_pin_drive/1` - the
call answers `{error, unsupported}` before any pin is made an output or an input, because a
whole-expander direction change cannot happen one channel at a time; make the pins one by one with
`set_direction/3`. The outputs are made first, then the inputs, each group in the one order
`set_direction/3` makes them in. The errors are `set_direction/3`'s.
""".
-spec set_direction(Name :: name(), Directions :: [direction()]) -> ok | {error, term()}.
set_direction(Name, Directions) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case check_list(Directions, direction, fun is_direction/1, Pins) of
                ok ->
                    case ic_of(Name) of
                        {ok, Ic} ->
                            case gpio_exp_config:single_pin_drive(Ic) of
                                true ->
                                    {error, unsupported};
                                false ->
                                    {Ins, Outs} = split_by(Directions, input, output),
                                    case call(Name, {set_directions, Outs, output}) of
                                        ok -> call(Name, {set_directions, Ins, input});
                                        {error, _} = Error -> Error
                                    end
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

-doc """
Reads the pull of every pin, pin 0 first.

Arity 1 is the whole expander. The answers come from the IC where the IC can be read, and from the
tracked state where it cannot: `{ok, Pulls}` with one `none`, `up` or `down` per pin, and
`undefined` where the pull cannot be known; the answer is never `floating`. `{error, unsupported}`
for an IC without pull resistors. The PI4IOE5V6408's pulls are read as the chip holds them, whatever
the last firmware left them with; the MCP230xx family answers its pull-ups. The errors are
`read/2`'s otherwise.
""".
-spec get_pull(Name :: name()) -> {ok, [pull() | undefined]} | {error, term()}.
get_pull(Name) ->
    case call(Name, pulls) of
        {ok, Pulls} -> {ok, [of_pull(P) || P <- Pulls]};
        Error -> Error
    end.

-doc """
Reads the pull of one pin.

Arity 2 is one pin. The answer comes from the IC where the IC can be read, and from the tracked
state where it cannot: `{ok, none}`, `{ok, up}`, `{ok, down}`, or `{ok, undefined}` where the pull
cannot be known; the answer is never `floating`. The pin is checked as `read/2` checks it;
`{error, unsupported}` for an IC without pull resistors; the errors are `read/2`'s otherwise.
""".
-spec get_pull(Name :: name(), Pin :: pin()) -> {ok, pull() | undefined} | {error, term()}.
get_pull(Name, Pin) ->
    case call(Name, pulls, Pin) of
        {ok, P} -> {ok, of_pull(P)};
        Error -> Error
    end.

-doc """
Gives one pin a pull of `none`, `up` or `down`.

Arity 3 is one pin. `floating` is accepted for `none` and means the same, and the getters answer
`none` and never `floating`. `{error, {invalid_value, pull, Pull}}` for any other `Pull`, refused
before the device is contacted; a `Pin` that is not a pin of the IC answers `{error, {invalid_value,
pin, Pin}}`, before anything is written as well; `{error, unsupported}` for an IC without pull
resistors, and for a pull its IC has no resistor for - the MCP230xx family has pull-ups only, and
refuses `none` as well as `down`.
""".
-spec set_pin_pull(Name :: name(), Pin :: pin(), Pull :: pull() | floating) -> ok | {error, term()}.
set_pin_pull(Name, Pin, Pull) when
    Pull =:= none; Pull =:= up; Pull =:= down; Pull =:= floating
->
    pin_call(
        Name,
        Pin,
        {set_pulls, [Pin],
            case Pull of
                floating -> none;
                _ -> Pull
            end}
    );
set_pin_pull(_Name, _Pin, Pull) ->
    {error, {invalid_value, pull, Pull}}.

-doc """
Gives every pin a pull, pin 0 first.

Arity 2 with a list is the whole expander. The list is pin 0 first, one pull per pin, each `none`,
`up`, `down` or `floating`: `floating` is accepted for `none` and means the same, and the getters
answer `none`, never `floating`. A term that is not a list, or a list of another length than the IC
has pins, answers `{error, {invalid_value, pull, Pulls}}`, and an entry that is none of them answers
`{error, {invalid_value, pull, Entry}}` - both before anything is written. The pins are changed
group by group, one write per distinct pull, `none` first, then `up`, then `down`. The errors are
`set_pin_pull/3`'s.
""".
-spec set_pin_pull(Name :: name(), Pulls :: [pull() | floating]) -> ok | {error, term()}.
set_pin_pull(Name, Pulls) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case check_list(Pulls, pull, fun is_pull/1, Pins) of
                ok ->
                    Normalized = [
                        case P of
                            floating -> none;
                            _ -> P
                        end
                     || P <- Pulls
                    ],
                    set_group(Name, group_by(Normalized, [none, up, down]));
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the active level of every pin, pin 0 first.

Arity 1 is the whole expander. The answer is the IC's input polarity inversion register: `{ok,
Acts}`
with one `high` or `low` per pin, `high` where the pin reads as it is and `low` where it reads
inverted, and `undefined` where it cannot be known; it comes from the IC where the IC can be read
and from the tracked state where it cannot. The inversion acts on what the pin reads, not on what
is driven; the PCA9554, PCA9555 and MCP230xx families have the register, and an IC without it
answers `{error, unsupported}`. The errors are `read/2`'s otherwise.
""".
-spec get_active(Name :: name()) -> {ok, [active() | undefined]} | {error, term()}.
get_active(Name) ->
    case call(Name, polarity) of
        {ok, Ps} -> {ok, [of_active(P) || P <- Ps]};
        Error -> Error
    end.

-doc """
Reads the active level of one pin.

Arity 2 is one pin. The answer is the IC's input polarity inversion register: `{ok, high}` where
the pin reads as it is, `{ok, low}` where it reads inverted, `{ok, undefined}` where it cannot be
known; it comes from the IC where the IC can be read and from the tracked state where it cannot.
The inversion acts on what the pin reads, not on what is driven; the PCA9554, PCA9555
and MCP230xx families have the register, and an IC without it answers `{error, unsupported}`.
The pin is checked as `read/2` checks it; the errors are `read/2`'s otherwise.
""".
-spec get_active(Name :: name(), Pin :: pin()) -> {ok, active() | undefined} | {error, term()}.
get_active(Name, Pin) ->
    case call(Name, polarity, Pin) of
        {ok, P} -> {ok, of_active(P)};
        Error -> Error
    end.

-doc """
Makes one pin count as active at `high` or `low`, inverting what it reads for `low`.

Arity 3 is one pin. `Level` is `high` or `low`: `high` leaves the pin reading as it is and `low`
makes it read inverted. This is the IC's input polarity inversion register, which acts on what the
pin reads and not on what is driven; the PCA9554, PCA9555 and MCP230xx families have the
register, and an IC without it answers `{error, unsupported}`. `{error, {invalid_value, active,
Level}}` for any other `Level`, refused before the device is contacted; a `Pin` that is not a pin
of the IC answers `{error, {invalid_value, pin, Pin}}`, before anything is written as well.
""".
-spec set_active(Name :: name(), Pin :: pin(), Level :: active()) -> ok | {error, term()}.
set_active(Name, Pin, Level) when Level =:= high; Level =:= low ->
    pin_call(Name, Pin, {set_polarity, [Pin], to_polarity(Level)});
set_active(_Name, _Pin, Level) ->
    {error, {invalid_value, active, Level}}.

-doc """
Makes every pin count as active at `high` or `low`, inverting what it reads for `low`.

Arity 2 with a list is the whole expander. The list is pin 0 first, one active level per pin, each
`high` or `low`: a term that is not a list, or a list of another length than the IC has pins,
answers `{error, {invalid_value, active, Levels}}`, and an entry that is neither answers `{error,
{invalid_value, active, Entry}}` - both before anything is written. The inverted pins are set
first, then the non-inverted ones. This is the IC's input polarity inversion register, which acts
on what the pins read and not on what is driven; the PCA9554, PCA9555 and MCP230xx families
have the register, and an IC without it answers `{error, unsupported}`. The errors are
`set_active/3`'s otherwise.
""".
-spec set_active(Name :: name(), Levels :: [active()]) -> ok | {error, term()}.
set_active(Name, Levels) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case check_list(Levels, active, fun is_active/1, Pins) of
                ok ->
                    Polarities = [to_polarity(L) || L <- Levels],
                    {Normals, Inverted} = split_by(Polarities, normal, inverted),
                    case call(Name, {set_polarity, Inverted, inverted}) of
                        ok -> call(Name, {set_polarity, Normals, normal});
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reports the state and function of every pin of one expander, keyed by pin.

Arity 1 is one expander. The answer `{ok, Report}` is a map from pin number to
`#{state => S, function => F}` for pin `0` to N - 1: `state` is the pin's actual level, from
the same source as `read/1` - the IC's input register where the IC can be read back, and the
tracked state where it cannot - and is `undefined` where the level cannot be known;
`function` is the pin's function on the board, `none` where the board wires the pin to
nothing, and `undefined` where no pin function map names it. `report/1` is the one summary
answer that is a map, a deliberate departure from the library's list convention. The errors
are those of `read/1` and `function/1`: `{error, not_started}`, `{error, timeout}`, `{error,
{unavailable, Why}}`, the transport error, or an error of the pin function map.
""".
-spec report(Name :: name()) -> {ok, report()} | {error, term()}.
report(Name) ->
    case read(Name) of
        {ok, Levels} ->
            case function(Name) of
                {ok, Functions} -> {ok, zip_report(Levels, Functions)};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the function of every pin of an expander, pin 0 first.

Arity 1 is the whole expander, a list with one entry per pin, the same list shape as `read/1`,
`get_direction/1`, `get_pull/1` and `get_active/1`; arity 2 is one pin. The answer is
configuration knowledge, not bus state: it comes from the expander's pin function map, merged
from the board's and the configuration's `pin_functions`, and both requests answer while the
driver has never started. An entry is the pin's function name, `none` where the map names the
pin wired to nothing, or `undefined` where no map names it. The errors are `{error, not_started}`,
`{error,
timeout}` and `{error, {unavailable, Why}}`.
""".
-spec function(Name :: name()) ->
    {ok, [function_name() | undefined]} | {error, term()}.
function(Name) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case call(Name, pin_functions) of
                {ok, Sparse} -> {ok, fill_functions(Sparse, Pins)};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Answers the function of one pin.

Arity 2 is one pin, arity 1 the whole expander. The answer is configuration knowledge, not bus
state, and both requests answer while the driver has never started: `{ok, F}` is the pin's
function name, `{ok, none}` for a pin wired to nothing, and `{ok, undefined}` where no pin
function map names it. A `Pin` that is not a non-negative integer is refused with `{error,
{invalid_value, pin, Pin}}` before the device is contacted, and one beyond the IC's pins with
the same term after. The errors are those three.
""".
-spec function(Name :: name(), Pin :: pin()) ->
    {ok, function_name() | undefined} | {error, term()}.
function(Name, Pin) when is_integer(Pin), Pin >= 0 ->
    case pin_count(Name) of
        {ok, Pins} ->
            case pin_ok(Pin, Pins) of
                ok ->
                    case call(Name, pin_functions) of
                        {ok, Sparse} -> {ok, maps:get(Pin, Sparse, undefined)};
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
function(_Name, Pin) ->
    {error, {invalid_value, pin, Pin}}.

-doc """
Starts the transport owner and builds the children of the devices.

The supervisor calls it with a one-element list holding the configuration `start_link/1`
gave it and the pid of the process that called it, already linked to that process and
trapping exits. It looks once more for a name in use, then starts the transport owner,
linked to this supervisor and watching it, and answers one permanent child per expander.
A name taken since the starter looked, or a bus or gpio port that cannot be opened, is
reported to the starter with the message the header defines, and the callback answers the
empty child list: the start stops the supervisor and answers the error, and the callback
never returns `{stop, _}`, which would take a caller that traps no exits down with the
supervisor.
""".
-spec init(Arg :: [{#config{}, pid()}]) -> {ok, {map(), [map()]}}.
init([{Config, Starter}]) ->
    case in_use(Config#config.expanders) of
        ok ->
            start_tree(Config, Starter);
        {error, {already_started, Name, _Pid} = Why} ->
            Starter ! ?START_FAILED(self(), Name, Why),
            {ok, {flags(), []}}
    end.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% One call to the device called `Name`, with the exits of gen_statem:call/3 turned
%% into error terms, both exit shapes of AtomVM and OTP caught. A name that is not an
%% atom can be registered nowhere, so it answers {error, not_started} instead of
%% raising.
-spec call(name(), term()) -> {ok, term()} | ok | {error, term()}.
call(Name, Request) when is_atom(Name) ->
    try gen_statem:call(Name, Request, ?CALL_TIMEOUT_MS) of
        Reply ->
            Reply
    catch
        exit:{noproc, _} -> {error, not_started};
        exit:noproc -> {error, not_started};
        exit:{timeout, _} -> {error, timeout};
        exit:timeout -> {error, timeout};
        exit:Reason -> {error, Reason}
    end;
call(_Name, _Request) ->
    {error, not_started}.

%% The same, for a per-pin read: the pin is checked against the device's answer.
-spec call(name(), term(), pin()) -> {ok, term()} | {error, term()}.
call(Name, Request, Pin) when is_integer(Pin), Pin >= 0 ->
    case call(Name, Request) of
        {ok, Values} -> pin_of(Values, Pin);
        {error, _} = Error -> Error
    end;
call(_Name, _Request, Pin) ->
    {error, {invalid_value, pin, Pin}}.

-spec pin_of([term()], pin()) -> {ok, term()} | {error, term()}.
pin_of(Values, Pin) when is_list(Values) ->
    case Pin < length(Values) of
        true -> {ok, lists:nth(Pin + 1, Values)};
        false -> {error, {invalid_value, pin, Pin}}
    end;
pin_of(_Other, Pin) ->
    {error, {invalid_value, pin, Pin}}.

%% Zips the levels of read/1 and the functions of function/1 into the map report/1 answers.
-spec zip_report([level() | undefined], [function_name() | undefined]) -> report().
zip_report(Levels, Functions) ->
    zip_report(Levels, Functions, 0, #{}).

-spec zip_report(
    [level() | undefined],
    [function_name() | undefined],
    pin(),
    report()
) -> report().
zip_report([], [], _Pin, Acc) ->
    Acc;
zip_report([State | States], [Function | Functions], Pin, Acc) ->
    zip_report(States, Functions, Pin + 1, Acc#{
        Pin => #{state => State, function => Function}
    }).

%% One function per pin, pin 0 first: the function the sparse map names, none where the map
%% names none, and undefined where the map names no pin.
-spec fill_functions(#{pin() => function_name()}, pos_integer()) ->
    [function_name() | undefined].
fill_functions(Sparse, Pins) ->
    fill_functions(Sparse, 0, Pins, []).

-spec fill_functions(
    #{pin() => function_name()},
    pin(),
    pos_integer(),
    [function_name() | undefined]
) -> [function_name() | undefined].
fill_functions(_Sparse, Pin, Pins, Acc) when Pin >= Pins ->
    lists:reverse(Acc);
fill_functions(Sparse, Pin, Pins, Acc) ->
    fill_functions(Sparse, Pin + 1, Pins, [maps:get(Pin, Sparse, undefined) | Acc]).

%% The pin count of a device's IC, which the device answers in either state.
-spec pin_count(name()) -> {ok, pos_integer()} | {error, term()}.
pin_count(Name) ->
    call(Name, pin_count).

%% The ic of a device's IC line, which the device answers in either state.
-spec ic_of(name()) -> {ok, ic()} | {error, term()}.
ic_of(Name) ->
    call(Name, ic).

%% A pin of an IC with `Pins` pins: a non-negative integer below the count.
-spec pin_ok(term(), pos_integer()) -> ok | {error, {invalid_value, pin, term()}}.
pin_ok(Pin, Pins) when is_integer(Pin), Pin >= 0, Pin < Pins ->
    ok;
pin_ok(Pin, _Pins) ->
    {error, {invalid_value, pin, Pin}}.

%% One call about one pin: the count comes from the device, the pin is checked
%% against it, then the request runs.
-spec pin_call(name(), pin(), term()) -> ok | {error, term()}.
pin_call(Name, Pin, Request) ->
    case pin_count(Name) of
        {ok, Pins} ->
            case pin_ok(Pin, Pins) of
                ok -> call(Name, Request);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

%% A list with one value per pin, each in its value set. A list of another length,
%% an improper list, or a term that is not a list answers the whole term as the value
%% refused; an element outside the value set answers that element.
-spec check_list(term(), atom(), fun((term()) -> boolean()), pos_integer()) ->
    ok | {error, {invalid_value, atom(), term()}}.
check_list(Values, Key, IsValue, Pins) when is_list(Values) ->
    case list_length(Values, Pins) of
        ok -> first_bad(Values, Key, IsValue);
        error -> {error, {invalid_value, Key, Values}}
    end;
check_list(Values, Key, _IsValue, _Pins) ->
    {error, {invalid_value, Key, Values}}.

%% `ok` when the list is proper and has exactly `Left` elements.
-spec list_length(term(), non_neg_integer()) -> ok | error.
list_length([], 0) ->
    ok;
list_length([_ | Rest], Left) when Left > 0 ->
    list_length(Rest, Left - 1);
list_length(_Rest, _Left) ->
    error.

-spec first_bad([term()], atom(), fun((term()) -> boolean())) ->
    ok | {error, {invalid_value, atom(), term()}}.
first_bad([], _Key, _IsValue) ->
    ok;
first_bad([Value | Rest], Key, IsValue) ->
    case IsValue(Value) of
        true -> first_bad(Rest, Key, IsValue);
        false -> {error, {invalid_value, Key, Value}}
    end.

-spec is_write_level(term()) -> boolean().
is_write_level(V) ->
    V =:= high orelse V =:= low orelse V =:= 0 orelse V =:= 1.

-spec is_active(term()) -> boolean().
is_active(V) ->
    V =:= high orelse V =:= low.

-spec is_direction(term()) -> boolean().
is_direction(V) ->
    V =:= input orelse V =:= output.

-spec is_pull(term()) -> boolean().
is_pull(V) ->
    V =:= none orelse V =:= up orelse V =:= down orelse V =:= floating.

%% The translation helpers at the API edge: atoms of the public API to the bits and
%% internal values of the drivers, and back.
-spec to_bit(term()) -> 0 | 1.
to_bit(high) -> 1;
to_bit(low) -> 0;
to_bit(N) when N =:= 0; N =:= 1 -> N.

-spec of_state(term()) -> high | low | undefined.
of_state(1) -> high;
of_state(0) -> low;
of_state(unknown) -> undefined.

-spec of_bit(term()) -> 0 | 1 | undefined.
of_bit(1) -> 1;
of_bit(0) -> 0;
of_bit(unknown) -> undefined.

-spec of_direction(term()) -> input | output | undefined.
of_direction(input) -> input;
of_direction(output) -> output;
of_direction(unknown) -> undefined.

-spec of_pull(term()) -> none | up | down | undefined.
of_pull(none) -> none;
of_pull(up) -> up;
of_pull(down) -> down;
of_pull(unknown) -> undefined.

-spec of_active(term()) -> high | low | undefined.
of_active(normal) -> high;
of_active(inverted) -> low;
of_active(unknown) -> undefined.

-spec to_polarity(term()) -> normal | inverted.
to_polarity(high) -> normal;
to_polarity(low) -> inverted.

%% Splits a full list of per-pin values into the pins of each of two values.
-spec split_by([term()], term(), term()) -> {[pin()], [pin()]}.
split_by(Values, First, Second) ->
    Indexed = index(Values),
    {[Pin || {Pin, V} <- Indexed, V =:= First], [Pin || {Pin, V} <- Indexed, V =:= Second]}.

-spec split_levels([0 | 1]) -> {[pin()], [pin()]}.
split_levels(Levels) ->
    Indexed = index(Levels),
    {[Pin || {Pin, 1} <- Indexed], [Pin || {Pin, 0} <- Indexed]}.

-spec group_by([term()], [term()]) -> [{term(), [pin()]}].
group_by(Values, Order) ->
    Indexed = index(Values),
    [{V, [Pin || {Pin, V2} <- Indexed, V2 =:= V]} || V <- Order].

-spec index([term()]) -> [{non_neg_integer(), term()}].
index(Values) ->
    index(Values, 0, []).

-spec index([term()], non_neg_integer(), [{non_neg_integer(), term()}]) ->
    [{non_neg_integer(), term()}].
index([], _N, Done) ->
    lists:reverse(Done);
index([Value | Rest], N, Done) ->
    index(Rest, N + 1, [{N, Value} | Done]).

-spec set_group(Name :: name(), [{term(), [pin()]}]) -> ok | {error, term()}.
set_group(_Name, []) ->
    ok;
set_group(Name, [{_Value, []} | Rest]) ->
    set_group(Name, Rest);
set_group(Name, [{Value, Pins} | Rest]) ->
    case call(Name, {set_pulls, Pins, Value}) of
        ok -> set_group(Name, Rest);
        {error, _} = Error -> Error
    end.

%% What start/1 does once the configuration has parsed: refuse a name that is in use,
%% then start the transports and one device per expander.
-spec start_parsed(#config{}) -> {ok, [name()]} | {error, term()}.
start_parsed(Config = #config{expanders = Expanders}) ->
    case in_use(Expanders) of
        ok -> start_unlinked(Config);
        {error, _} = Error -> Error
    end.

-spec start_unlinked(#config{}) -> {ok, [name()]} | {error, term()}.
start_unlinked(Config) ->
    Starter = self(),
    case bus_start(Config, Starter) of
        {ok, Handles, Owner} ->
            Expanders = stamp_expanders(
                Config#config.expanders, Handles, Config#config.bus
            ),
            start_devices(Expanders, Starter, Owner, []);
        {error, Why} ->
            {error, {start_failed, bus, Why}}
    end.

%% The transports of the unlinked tree: the owner's handles, or false when the
%% configuration only hands over an I2C bus and the tree needs no owner.
-spec bus_start(#config{}, pid()) ->
    {ok, map() | false, pid() | false} | {error, term()}.
bus_start(#config{i2c = undefined, gpio = undefined}, _Starter) ->
    {ok, false, false};
bus_start(Config, Starter) ->
    case gpio_exp_bus:start({open, Config, Starter}) of
        {ok, Owner} ->
            case gpio_exp_bus:handle(Owner) of
                {ok, Handles} ->
                    {ok, Handles, Owner};
                {error, Why} ->
                    gpio_exp_bus:stop(Owner),
                    {error, Why}
            end;
        {error, Why} ->
            {error, Why}
    end.

%% Stamps each expander with the handle of its own transport: a GPIO-driven expander,
%% whose record has no address, takes the gpio handle; an I2C expander takes the i2c
%% handle of the owner, or the bus the caller handed over when the tree started no
%% owner. `Handles` is the map the owner answered, or false for a handed-over bus.
-spec stamp_expanders([#expander{}], map() | false, undefined | term()) -> [#expander{}].
stamp_expanders(Expanders, false, HandedOver) ->
    [Expander#expander{bus = HandedOver} || Expander <- Expanders];
stamp_expanders(Expanders, Handles, HandedOver) ->
    [
        Expander#expander{
            bus =
                case Expander of
                    #expander{address = undefined} -> maps:get(gpio, Handles);
                    #expander{} -> maps:get(i2c, Handles, HandedOver)
                end
        }
     || Expander <- Expanders
    ].

-spec start_devices([#expander{}], pid(), pid() | false, [name()]) ->
    {ok, [name()]} | {error, term()}.
start_devices([], _Starter, _Owner, Started) ->
    {ok, lists:reverse(Started)};
start_devices([Expander | Rest], Starter, Owner, Started) ->
    case gpio_exp_device:start(Expander) of
        {ok, _Pid} ->
            Name = Expander#expander.name,
            case ready(Name) of
                ok ->
                    start_devices(Rest, Starter, Owner, [Name | Started]);
                {error, Why} ->
                    case Expander#expander.optional of
                        true ->
                            start_devices(Rest, Starter, Owner, [Name | Started]);
                        false ->
                            stop_one(Name),
                            stop_names(Started),
                            stop_owner(Owner),
                            {error, {start_failed, Name, Why}}
                    end
            end;
        {error, Why} ->
            stop_names(Started),
            stop_owner(Owner),
            {error, {start_failed, Expander#expander.name, Why}}
    end.

-spec stop_owner(pid() | false) -> ok | {error, term()}.
stop_owner(false) ->
    ok;
stop_owner(Owner) ->
    gpio_exp_bus:stop(Owner).

%% A non-optional device must have answered its first read; the `driven` request is
%% the probe, which costs no bus time on an IC that cannot be read back and one read on
%% one that can.
-spec ready(name()) -> ok | {error, term()}.
ready(Name) ->
    case call(Name, driven) of
        {ok, _} -> ok;
        {error, _} = Error -> Error
    end.

%% What start_link/1 does once the configuration has parsed: refuse a name that is in
%% use, then start the supervisor, whose callback starts the transport owner and the devices.
-spec start_link_parsed(#config{}) -> {ok, pid()} | {error, term()}.
start_link_parsed(Config = #config{expanders = Expanders}) ->
    case in_use(Expanders) of
        ok -> start_link_supervisor(Config);
        {error, _} = Error -> Error
    end.

-spec start_link_supervisor(#config{}) -> {ok, pid()} | {error, term()}.
start_link_supervisor(Config) ->
    case supervisor:start_link(?MODULE, [{Config, self()}]) of
        {ok, Supervisor} ->
            case find_start_failed(Supervisor) of
                false ->
                    {ok, Supervisor};
                {Id, Why} ->
                    stop_supervisor(Supervisor),
                    start_failure(Id, Why)
            end;
        {error, {shutdown, {failed_to_start_child, Id, WhyRaw}}} ->
            {error, {start_failed, Id, child_failure(WhyRaw)}};
        {error, _} = Error ->
            Error
    end.

%% The error a report of the callback answers: a transport that could not be opened, or
%% an expander's name taken since start_link_parsed/1 looked.
-spec start_failure(term(), term()) -> {error, term()}.
start_failure(bus, Why) ->
    {error, {start_failed, bus, Why}};
start_failure(Name, {already_started, Name, _Pid} = Why) ->
    {error, Why}.

%% The report the callback sends its starter when an expander's name is in use or the
%% bus could not be opened. The report is in the starter's mailbox before
%% supervisor:start_link/2 returns, the callback having run to its end before the start
%% is acknowledged, so `after 0` is enough; a report of another supervisor is left
%% alone.
-spec find_start_failed(pid()) -> false | {term(), term()}.
find_start_failed(Supervisor) ->
    receive
        ?START_FAILED(Supervisor, Id, Why) -> {Id, Why}
    after 0 ->
        false
    end.

-spec in_use([#expander{}]) -> ok | {error, term()}.
in_use([]) ->
    ok;
in_use([#expander{name = Name} | Rest]) ->
    case whereis(Name) of
        undefined -> in_use(Rest);
        Pid -> {error, {already_started, Name, Pid}}
    end.

-spec flags() -> map().
flags() ->
    #{strategy => one_for_one, intensity => 3, period => 5}.

%% The transport owner and the children of the devices; see init/1. The transport owner
%% is linked to this supervisor, is not a child, and is told here who its owner is.
-spec start_tree(#config{}, pid()) -> {ok, {map(), [map()]}}.
start_tree(Config, Starter) ->
    case init_bus(Config, Starter) of
        {ok, Handles} ->
            Expanders = stamp_expanders(
                Config#config.expanders, Handles, Config#config.bus
            ),
            Children = [device_child(Expander) || Expander <- Expanders],
            {ok, {flags(), Children}};
        {error, Why} ->
            Starter ! ?START_FAILED(self(), bus, Why),
            {ok, {flags(), []}}
    end.

-spec init_bus(#config{}, pid()) -> {ok, map() | false} | {error, term()}.
init_bus(#config{i2c = undefined, gpio = undefined}, _Starter) ->
    {ok, false};
init_bus(Config, _Starter) ->
    %% The owner of the transport owner is this supervisor: self() here is the
    %% supervisor, whose death in any way closes what the owner opened.
    case gpio_exp_bus:start_link({open, Config, self()}) of
        {ok, Owner} ->
            case gpio_exp_bus:handle(Owner) of
                {ok, Handles} ->
                    {ok, Handles};
                {error, Why} ->
                    gpio_exp_bus:stop(Owner),
                    {error, Why}
            end;
        {error, Why} ->
            {error, Why}
    end.

%% The child spec of one device: its name and its record, in the one argument that a
%% restart passes to start_link again.
-spec device_child(#expander{}) -> map().
device_child(Expander) ->
    #{
        id => Expander#expander.name,
        start => {gpio_exp_device, start_link, [Expander]},
        restart => permanent,
        shutdown => 5000,
        type => worker,
        modules => [gpio_exp_device]
    }.

%% The reason of a child that failed to start. On AtomVM the supervisor wraps it with
%% the child record; on OTP the reason arrives as it is. A child's start can fail only
%% with {already_started, Pid}, the race that in_use/1 has lost to another process.
-spec child_failure(term()) -> term().
child_failure({{already_started, _Pid} = Why, _Child}) ->
    Why;
child_failure(Why) ->
    Why.

%% One stop of a device, by name or pid, through the device's own stop. A name is
%% looked up with whereis/1 first: on AtomVM, a stop of a name that is not
%% registered raises badarg and leaves a stray 'DOWN' in the caller's mailbox.
-spec stop_one(name() | pid()) -> ok | {error, term()}.
stop_one(Name) when is_atom(Name) ->
    case whereis(Name) of
        undefined -> ok;
        Pid -> stop_one(Pid)
    end;
stop_one(Pid) when is_pid(Pid) ->
    gpio_exp_device:stop(Pid).

%% The stop of the supervisor of a tree, with a process that is not running
%% answered as ok.
-spec stop_supervisor(pid()) -> ok | {error, term()}.
stop_supervisor(Pid) ->
    try gen_server:stop(Pid, normal, ?STOP_TIMEOUT_MS) of
        ok -> ok
    catch
        exit:noproc -> ok;
        exit:{noproc, _} -> ok;
        error:timeout -> {error, timeout};
        exit:{timeout, _} -> {error, timeout};
        exit:timeout -> {error, timeout};
        _Class:Reason -> {error, Reason}
    end.

%% The devices of a failed start, as they were started, newest first.
-spec stop_names([name()]) -> ok.
stop_names(Names) ->
    lists:foreach(fun stop_one/1, Names).
