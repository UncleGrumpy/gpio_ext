<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# pcf8574_keys

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it reads seven buttons
and lights one LED on an NXP PCF8574 breakout at its default address `16#20`, printing
the pressed pins on the serial console.

The PCF8574 has a quasi-bidirectional port with no direction register. A pin written
high is a weak current pull-up only, so an outside switch to ground overrules it and
the pin reads low; a pin written low is driven hard low. The latch is write-only, so
the driver keeps a shadow of it and rewrites the whole register on every drive. The
example writes the whole port with `write/2` - high on the button pins 0 to 6 and low
on pin 7 - and then reads the port every 100 ms with `read/1` and prints the button
pins that read low:

    pressed pins: []

Pin 7 drives the LED low and is not scanned.

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | NXP PCF8574, 8-bit quasi-bidirectional I2C IO expander, pins P0 to P7 | NXP PCF8574 datasheet |
| Address | `16#20` (address pins low; the family answers `16#20..16#27`) | NXP PCF8574 datasheet; default address of `gpio_exp_config` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| Buttons | seven buttons on pins 0 to 6, each a switch to GND; a written high is the weak pull-up | this example's wiring; the port's behaviour is the chip's (`docs/ic/pcf8574.md`) |
| LED | pin 7, wired from 3V3 through a series resistor to the pin; the low drive lights it | this example's wiring |

## Has not run on hardware

The example is verified to compile, pack and run on a host build of AtomVM against stand-ins for the
`i2c` and `gpio` modules; the board run is pending.

## Building

With the library source in this repository, through the `_checkouts` symlink:

```sh
mkdir -p _checkouts
ln -sfn ../../.. _checkouts/gpio_exp
rebar3 compile
rebar3 atomvm packbeam
```

For information about how to build and flash this application, see the
[`atomvm_rebar3_plugin`](https://github.com/atomvm/atomvm_rebar3_plugin) Github repository.
