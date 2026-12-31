<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# `gpio_exp`

IO expander drivers for AtomVM, over I2C and over GPIO lines: one configuration map starts every
expander of a board, and the pins of each are read and set by name, from plain Erlang.

## Supported IO expanders

| `ic` | ICs | Pins | Addresses | Read back |
| --- | --- | --- | --- | --- |
| `aw9523b` | Awinic AW9523B | 16 | `16#58..16#5B` | yes |
| `ch32v003` | WCH CH32V003 with Waveshare's expander firmware | 8 | `16#24`, fixed | no |
| `ch422g` | WCH CH422G | 12 | `16#24`, fixed | no |
| `hc138` | TI SN74HC138 and the family's 3-to-8 decoders | 8 | GPIO lines, no addresses | no |
| `hc164` | TI SN74HC164, 74HCT164 | 8 | GPIO lines, no addresses | no |
| `hc165` | TI SN74HC165, 74HCT165 | 8 | GPIO lines, no addresses | inputs only |
| `hc4051` | onsemi/TI 74HC4051, CD74HC4051, HCT, 4000-family equivalents | 8 | GPIO lines, no addresses | inputs only |
| `hc4067` | TI CD74HC4067, onsemi MC14067B, HEF4067B | 16 | GPIO lines, no addresses | inputs only |
| `hc595` | TI SN74HC595, 74HCT595, TI TPIC6B595 | 8 | GPIO lines, no addresses | no |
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

The read-back column says whether the IC's output state can be read from the chip; an IC that
cannot is served from the driver's shadow, which starts at the `initial` bitmap of the
configuration, and `inputs only` marks a chip whose pins are all inputs, which the driver reads
from the chip. The 74HC4051 and 74HC4067 take one-pin drives through the common line and read back
their inputs only, the driven level answered from the driver's shadow. The GPIO-driven chips sit
on no board of the pin function maps: their configuration names the MCU lines they are wired to. 

## Where the expanders are found

### ESP32 family boards:

- PI4IOE5V6408 is used twice (both addresses) on the M5Stack Tab5
- AW9523B is used on the M5Stack CoreS3
- CH32V003 is the output expander of the Waveshare ESP32-S3-CAM
- CH422G is on the Waveshare ESP32-S3 display boards
- 74HC138 is the keyboard controller of the M5Stack Cardputer
- TCA8418 is the keyboard controller of the M5Stack Cardputer Adv
- AW9523 + PI4IOE5V6408 both found together on the M5Stack StamPLC
- XL9535QF24 (PCA9555-compatible 16-bit) is found on the DFRobot UNIHIKER K10 (ESP32-S3-WROOM-1)
- TCA9554 used on Waveshare ESP32-S3-Touch-AMOLED-1.75 and ESP32-S3-Touch-LCD-4B
- TCA9555 used on Waveshare ESP32-S3-AUDIO-Board
- PCF8574 a pair is used on Kincony KC868-A16 (ESP32, 16-channel relay board)
- TCA9555 + AW9523 are bothused on CircuitMess NASA Mars Perseverance Rover (ESP32-S3)

### RP2 family boards:

- MCP23008 configurable digital I/O for LinuxCNC on RP23CNC / PicoBOB Deluxe (StepperNinja)
- MCP23017 configurable digital I/O for LinuxCNC on RP23CNC / PicoBOB Deluxe (StepperNinja)
- TCA9535 configurable digital I/O for LinuxCNC on RP23CNC / PicoBOB Deluxe (StepperNinja)
- TCA9555 configurable digital I/O for LinuxCNC on RP23CNC / PicoBOB Deluxe (StepperNinja)
- TCA9555 buttons and slow-speed pins on PGArmboy
- TCA9555 extra switch inputs on SIMINPUT (rev 1 and 2)

The rest are the classic expanders of I2C breakout boards and add-on modules.

## Features

- One `gen_statem` per expander under a supervisor: a crashed device is restarted with everything
  else of the tree staying up, and a device whose driver cannot start is retried on a timer
- Read the actual level of the line as `high`, `low` or `undefined`, per pin or for every pin at
  once
- Drive pins and change directions, pulls and polarity inversions, per pin or for all pins at once
- `undefined` instead of a guess: a level the library cannot know is answered as `undefined`,
  per pin
- The output state of an IC that can be read back is written read-modify-write, so the other pins
  keep their levels across warm reboots and when other code shares the chip
- Pure Erlang over the built-in `i2c` and `gpio` modules of AtomVM, with no NIFs of its own: the
  ESP32 port driver or, with `use_nif => true`, the resource NIF, and the Pico and STM32 alike
- The GPIO-driven chips of the IC table, driven over the built-in `gpio` module on the lines the
  configuration names, with chains of the shift registers as one expander
- The pin function maps of the header for the boards `boards/0` lists, a custom map over them, and
  the `none` and `undefined` answers
- One report of the state and function of every pin, per expander

## Boards

The boards whose pin functions the library knows are `tab5`, `tlora_pager` and `waveshare_s3_cam`,
the three atoms `boards/0` answers. Their maps are the macros of
`include/pin_function_map.hrl`, one macro per board with the source of every board's facts beside
it; only facts verified in those sources are in the header, and polarity is marked in the adjacent
comment, not in the atom. A board's map goes from an expander identity to the functions of its
pins: an I2C expander is identified by `{Ic, Address}`, the `ic` atom and 7-bit address it is
configured at, and a GPIO-driven expander by its `name` atom. A pin's value is the atom naming what
it does on the board; `none` marks a pin the board wires to nothing, and every lookup answers
`undefined` where no entry names the pin.

An application includes the header with the `-include_lib` form:

```erlang
-include_lib("gpio_exp/include/pin_function_map.hrl").
```

It resolves through the code path into the installed dependency; the bare `-include` form
resolves only from this project's own directory.

The `board` key also accepts `custom` for a board the header does not know. Its map is the
`PIN_FUNCTIONS_CUSTOM` macro of the same header, empty by default: put the board's map there in
your build of the header to include a custom function map, and the `pin_functions` configuration
key then only overrides its pins. Without a header map, pass the whole map with `pin_functions`.

A board names the functions of its pins, and a `pin_functions` custom map also names pins the
board's map leaves unnamed, and overrides single pins of it:

```erlang
{ok, Supervisor} = gpio_exp:start_link(#{
    i2c => #{scl => 21, sda => 22, clock_speed_hz => 100000},
    board => waveshare_s3_cam,
    pin_functions => #{
        {ch32v003, 16#24} => #{5 => status_led}
    },
    expanders => [
        #{ic => ch32v003, name => cam_ctl, address => 16#24}
    ]
}),
{ok, status_led} = gpio_exp:function(cam_ctl, 5).
```

## Configuration

The top-level map of `gpio_exp:start/1` and `gpio_exp:start_link/1`:

| Key | Type | Meaning |
| --- | --- | --- |
| `i2c` | map or bus handle | The parameters of the bus the library opens, or a bus the application opened, which the library keeps and never closes |
| `gpio` | map | The GPIO transport, empty today |
| `board` | atom | One of the three boards `boards/0` answers, or `custom` |
| `pin_functions` | map | Custom pin functions per expander identity, in the header's shape |
| `expanders` | non-empty list of maps | One expander per map, in start order |

The `i2c` key is required for an I2C expander, `gpio` is independent of it, and no other key is
accepted. A GPIO-driven expander needs `gpio`, and a mixed tree with both kinds is allowed. The
`i2c` key may instead name an open bus, which the library keeps and never closes. The `i2c` map:

| Key | Valid | Meaning |
| --- | --- | --- |
| `scl` | non-negative integer, required | The GPIO of the clock line |
| `sda` | non-negative integer, required | The GPIO of the data line |
| `clock_speed_hz` | positive integer | The bus speed |
| `use_nif` | boolean | ESP32: `true` opens the bus with the resource NIF, not the port driver |
| `send_timeout_ms` | positive integer or `infinity` | ESP32 NIF: the bound of each transfer, 500 ms unless given |

An expander's map:

| Key | Default | Valid | Meaning |
| --- | --- | --- | --- |
| `ic` | required | an atom `ic_list/0` lists | Selects the driver and the IC's defaults |
| `name` | required | atom | The registered name of the device, unique in the configuration |
| `address` | the IC's | `0..127` | The 7-bit I2C address; refused on a GPIO-driven IC |
| `lines` | required for a GPIO-driven IC | map of role to line | The GPIO lines of the IC's roles; refused on an I2C IC |
| `chips` | `1` | positive integer; more than one chip only on the chainable `hc595` and `hc165` | The number of chained ICs; `pins` is that many times the IC's base count |
| `initial` | the IC's, else `0` | `0 .. 2^pins - 1` | The `initial` bitmap of an IC that cannot be read back; refused on a GPIO-driven IC |
| `optional` | `false` | boolean | An IC absent at start does not fail `start/1` |
| `retry_ms` | `5000` | integer, at least `50` | The time between two attempts to start the driver again |

A line is a non-negative integer, `{Bank, Pin}` with `Bank` one of `a` to `k` and `Pin` `0..15`,
or `{wl, 0..2}`, the shapes `m:gpio_exp_gpio` takes. A wrong configuration starts nothing, and
`start/1` and `start_link/1` answer the parser's error as it is: the terms include
`{unknown_board, Board}`, `{unknown_expander, Key}`, `{missing, gpio}`,
`{missing, {lines, Role}}`, `{duplicate_line, Line}`, `{invalid_value, chips, Value}` and
`{unknown_key, {lines, Role}}`; the tables in the module doc of `src/gpio_exp.erl` list every term.

## Usage

The M5Stack Tab5 carries two PI4IOE5V6408, at `16#43` for its peripherals and `16#44` for its power
switches, on the board's system bus, SDA on GPIO 31 and SCL on GPIO 32:

```erlang
{ok, Supervisor} = gpio_exp:start_link(#{
    i2c => #{scl => 32, sda => 31, clock_speed_hz => 100000},
    board => tab5,
    expanders => [
        #{ic => pi4ioe5v6408, name => tab5_io, address => 16#43},
        #{ic => pi4ioe5v6408, name => tab5_power, address => 16#44}
    ]
}),

%% Pin 0 of the power expander is the rail of the board's radio: raise it.
ok = gpio_exp:write(tab5_power, 0, 1),
{ok, high} = gpio_exp:read(tab5_power, 0),

%% Pin 7 of the other expander reads the headphone jack: high once a jack is
%% plugged in, low while the pull-down of the pin has its way.
{ok, Headphones} = gpio_exp:read(tab5_io, 7),

%% The actual level of every pin, pin 0 first.
{ok, Levels} = gpio_exp:read(tab5_io),

%% The report of the same expander, one entry per pin, and the function of pin 0.
{ok, Report} = gpio_exp:report(tab5_io),
#{state := _, function := wifi_antenna_select} = maps:get(0, Report),
{ok, wifi_antenna_select} = gpio_exp:function(tab5_io, 0),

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
ok = gpio_exp:write(cam_ctl, 4, 1),
{ok, [low, low, low, low, high, low, low, low]} = gpio_exp:read(cam_ctl),
{error, unsupported} = gpio_exp:set_pin_pull(cam_ctl, 2, up).
```

The calls:

- `read/2` and `read/1`, the actual level of the line: `high`, `low` or `undefined`
- `digital_read/2`, the level as `0`, `1` or `undefined`
- `write/3` and `write/2`, drive a level (`high`, `low`, `0` or `1`) and make the pin an output;
  `write/2` answers `{error, unsupported}` for the 74HC138 and the two multiplexers, before
  anything is driven
- `set_direction/3` and `set_direction/2`, input or output; `set_direction/2` answers
  `{error, unsupported}` for the 74HC138 and the two multiplexers, before anything is made an
  output or an input
- `get_direction/2` and `get_direction/1`, the direction of one pin or of every pin
- `set_pin_pull/3` and `set_pin_pull/2`, where the IC has pull resistors; `floating` is accepted
  for `none`
- `get_pull/2` and `get_pull/1`, the pull of one pin or of every pin
- `set_active/3` and `set_active/2`, where the IC has a polarity register
- `get_active/2` and `get_active/1`, the active level of one pin or of every pin: `high`, `low`
  or `undefined`
- `boards/0`, the atoms of the boards whose pin functions the library knows
- `report/1`, the state and function of every pin of one expander in one map, keyed by pin,
  each value `#{state => S, function => F}` with `state` `high`, `low` or `undefined`
- `function/2` and `function/1`, one pin's function, or every pin's function in a list with pin 0
  first; `none` for a pin wired to nothing, `undefined` where no map names it

The names follow AtomVM's `gpio` module, with the expander's `name` where `gpio` takes a handle.
A state answer comes from the IC where the IC can be read and from the tracked state where it
cannot, `undefined` where neither knows, and a pin function answers `none` for a pin wired to
nothing and `undefined` where no map names it. A feature the IC does not have answers
`{error, unsupported}`. A failed transport call answers `{error, {i2c_error, Why}}` for an I2C
expander or `{error, {gpio_error, Why}}` for a GPIO-driven one; `m:gpio_exp_i2c` and
`m:gpio_exp_gpio` document the `Why` terms. The errors of every call are the table in the
module doc of `src/gpio_exp.erl`.

## Examples

Under `examples/`, one rebar3 project per driver family; each has its own README
with the wiring and its sources.

| Example | IC | Board or wiring | What it shows |
| --- | --- | --- | --- |
| `pca9554_led` | PCA9554A | breakout, `16#38` | `write/3`, `read/2`, `get_direction/2` |
| `pca9555_walk` | PCA9555 | breakout, `16#20`, 16 LEDs | `write/2` walking one bit |
| `mcp23017_banks` | MCP23017 | breakout, `16#20` | bank directions, pull-ups, polarity inversion |
| `pcf8574_keys` | PCF8574 | breakout, `16#20`, 7 buttons + LED | the quasi-bidirectional port |
| `pi4io_tab5` | PI4IOE5V6408 | `tab5`, `16#43` and `16#44` | `report/1` of both, `function/2`, one input read |
| `aw9523b_leds` | AW9523B | breakout, `16#58`, LEDs on P0 | GPIO drive only, LED mode not yet |
| `ch32v003_cam` | CH32V003 | `waveshare_s3_cam`, `16#24` | the two named pins driven, `report/1` |
| `ch422g_outputs` | CH422G | breakout, `16#24` | output pins driven, inputs read, pins 8..11 output-only |
| `hc595_leds` | 74HC595 | breakout, two chained chips | `write/2` over 16 pins |
| `hc164_leds` | 74HC164 | breakout | a pattern shifted by `write/3` |
| `hc165_buttons` | 74HC165 | breakout, two chained chips | `read/1` of 16 inputs |
| `hc4051_switch` | 74HC4051 | breakout on five GPIO lines | read cycle, then drive one channel and back |
| `hc138_rows` | 74HC138 | breakout on three GPIO lines | the one low output walked over the eight |

## Including it in your application

```erlang
{deps, [
    {gpio_exp, {git, "https://github.com/UncleGrumpy/gpio_exp", {branch, "main"}}}
]}.
```

The application's `start/0` calls `gpio_exp:start_link/1` with the configuration map and
keeps the supervisor pid it returns; `gpio_exp:stop/1` with that pid stops the tree.

When the application is packed into an AtomVM image, the library is packed with it, and every
module of the library is kept by Packbeam's prune: the entry module names the modules it calls, the
registry of `gpio_exp_config` names each driver module, and the device names the driver
behaviour for the check it makes at start, so nothing is left out of the image. Check it with
`rebar3 atomvm packbeam --list`: every `gpio_exp_*` module is in the list, the entry module
marked `*`.

## Build and flash

```
rebar3 compile
rebar3 eunit
rebar3 atomvm packbeam --list
```

`rebar3 eunit` runs on the host, with the AtomVM `i2c` and `gpio` modules replaced by the
stand-ins in `test/`; no test reaches hardware.

> On a stock AtomVM 0.7 image an application is flashed at its `main.avm` offset `0x250000`, while
> `rebar3 atomvm esp32_flash` still defaults to `0x210000`, which lies inside the image's
> `boot.avm` there: pass the offset, `-o 0x250000`, and check the
> `esptool.py ... write_flash` line the plugin prints before it runs.

## Not yet

- interrupt pins and the event messages they would send
- polling with a listener process
- analog reads through a multiplexer (`esp_adc`), which are not supported yet and may be added
  later
- the 74HC4052/4053 switches
- configuring the 74HC138's enable pins and the 74HC165's `clk_inh`
- the PWM and ADC commands of the CH32V003's firmware
- the LED mode and dimming registers of the AW9523B
- the keypad scan engine and key event FIFO of the TCA8418
- one bus per device, where a tree has one bus today
- restarting one device alone, without its supervisor restarting it at once

This library requires OTP 27 or newer to build and runs on AtomVM release-0.7 or later.
