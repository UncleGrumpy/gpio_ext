<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# `gpio_exp`

I2C IO expander drivers for AtomVM: one configuration map starts every expander of a board, and
the pins of each are read and set by name, from plain Erlang.

## Supported IO expanders

| `ic` | ICs | Pins | Addresses | Read back |
| --- | --- | --- | --- | --- |
| `aw9523b` | Awinic AW9523B | 16 | `16#58..16#5B` | yes |
| `ch32v003` | WCH CH32V003 with Waveshare's expander firmware | 8 | `16#24`, fixed | no |
| `ch422g` | WCH CH422G | 12 | `16#24`, fixed | no |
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
configuration. 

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

## Board pin functions

The `board` key accepts `custom` for a board the header does not know. Its map is the
`PIN_FUNCTIONS_CUSTOM` macro of `include/pin_function_map.hrl`, empty by default: put the board's
map there in your build of the header to include a custom function map, and the `pin_functions`
configuration key then only overrides its pins. Without a header map, pass the whole map with
`pin_functions`.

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
- Pure Erlang over the built-in `i2c` module of AtomVM, with no NIFs of its own: the ESP32 port
  driver or, with `use_nif => true`, the resource NIF, and the Pico and STM32 alike

## Usage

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
ok = gpio_exp:write(tab5_power, 0, 1),
{ok, high} = gpio_exp:read(tab5_power, 0),

%% Pin 7 of the other expander reads the headphone jack: high once a jack is
%% plugged in, low while the pull-down of the pin has its way.
{ok, Headphones} = gpio_exp:read(tab5_io, 7),

%% The actual level of every pin, pin 0 first.
{ok, Levels} = gpio_exp:read(tab5_io),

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

The per-pin calls and their all-pin forms:

- `read/2` and `read/1`, the actual level of the line: `high`, `low` or `undefined`
- `digital_read/2`, the level as `0`, `1` or `undefined`
- `write/3` and `write/2`, drive a level (`high`, `low`, `0` or `1`) and make the pin an output
- `set_direction/3` and `set_direction/2`, input or output
- `get_direction/2` and `get_direction/1`, the direction of one pin or of every pin
- `set_pin_pull/3` and `set_pin_pull/2`, where the IC has pull resistors; `floating` is accepted
  for `none`
- `get_pull/2` and `get_pull/1`, the pull of one pin or of every pin
- `set_active/3` and `set_active/2`, where the IC has a polarity register
- `get_active/2` and `get_active/1`, the active level of one pin or of every pin: `high`, `low`
  or `undefined`

The names follow AtomVM's `gpio` module, with the expander's `name` where `gpio` takes a handle.
A state answer comes from the IC where the IC can be read and from the tracked state where it
cannot, `undefined` where neither knows. A feature the IC does not have answers
`{error, unsupported}`. A failed transport call answers `{error, {i2c_error, Why}}` for an I2C
expander or `{error, {gpio_error, Why}}` for a GPIO-driven one; `m:gpio_exp_i2c` and
`m:gpio_exp_gpio` document the `Why` terms. The errors of every call are the table in the
module doc of `src/gpio_exp.erl`.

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

`rebar3 eunit` runs on the host, with the AtomVM `i2c` module replaced by the stand-in in
`test/`; no test reaches hardware.

> On a stock AtomVM 0.7 image an application is flashed at its `main.avm` offset `0x250000`, while
> `rebar3 atomvm esp32_flash` still defaults to `0x210000`, which lies inside the image's
> `boot.avm` there: pass the offset, `-o 0x250000`, and check the
> `esptool.py ... write_flash` line the plugin prints before it runs.

## Not yet

- interrupt pins and the event messages they would send
- polling with a listener process
- named pin functions, so a pin can be called by what it does on the board
- the PWM and ADC commands of the CH32V003's firmware
- the LED mode and dimming registers of the AW9523B
- the keypad scan engine and key event FIFO of the TCA8418
- example applications
- one bus per device, where a tree has one bus today
- restarting one device alone, without its supervisor restarting it at once

This library requires OTP 27 or newer to build and runs on AtomVM release-0.7 or later.
