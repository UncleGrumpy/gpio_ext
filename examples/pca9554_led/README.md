<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# pca9554_led

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it blinks an LED and
reads a button on an NXP PCA9554A breakout at its default address `16#38`, printing on
the serial console. The example starts the library, blinks the LED on pin 0 low then
high once, prints the directions of pin 0 and pin 1, and then reads the button on pin
1 every 200 ms and prints the answer:

    direction pin 0: {ok,output}
    direction pin 1: {ok,input}
    button: {ok,high}

A button to GND with an external pull-up reads high while released and low while
pressed; the driver reads the pin's actual level with `read/2`.

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | NXP PCA9554A, 8-bit I2C IO expander, pins P0 to P7 | NXP PCA9554A datasheet |
| Address | `16#38` (address pins low; the `A` part answers `16#38..16#3F`) | NXP PCA9554A datasheet; default address of `gpio_exp_config` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| LED | pin 0 (P0), through a series resistor to GND | this example's wiring |
| Button | pin 1 (P1), switched to GND, with an external pull-up to 3V3 | this example's wiring; the PCA9554A has no pull resistors (`docs/ic/pca9554.md`) |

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
