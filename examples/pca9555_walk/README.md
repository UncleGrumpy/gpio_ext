<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# pca9555_walk

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it walks one lit LED
across sixteen LEDs on an NXP PCA9555 breakout at its default address `16#20`,
printing on the serial console. The example starts the library and then, every 100 ms,
drives the whole sixteen-entry list with `write/2` so that one pin is high and the
rest low, reads the levels back with `read/1`, and prints the lit pin and the answer.
The lit pin moves from pin 0 to pin 15 and back again:

    pin 0 high, levels: {ok,[high,low,low,low,low,low,low,low,low,low,low,low,low,low,low,low]}

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | NXP PCA9555, 16-bit I2C IO expander, port 0 pins 0 to 7 and port 1 pins 8 to 15 | NXP PCA9555 datasheet |
| Address | `16#20` (address pins low; the family answers `16#20..16#27`) | NXP PCA9555 datasheet; default address of `gpio_exp_config` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| LEDs | sixteen LEDs on pins 0 to 15, each through a series resistor to GND | this example's wiring; high lights each LED |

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
