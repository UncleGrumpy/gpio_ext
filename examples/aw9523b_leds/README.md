<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# aw9523b_leds

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it chases one LED
around the P0 bank of an Awinic AW9523B breakout at its default address `16#58`,
printing on the serial console.

The chip's LED mode and dimming registers are not supported yet by the library, so
the example drives plain GPIO levels only. It starts the library and then, every
100 ms, writes the whole sixteen-pin list with `write/2` so that one P0 pin is low and
the other seven are high, moving the lit LED from pin 0 to pin 7:

    LED on pin 0

The P0 bank powers up open-drain (`docs/ic/aw9523b.md`), so the LEDs are wired
active-low. The P1 bank, pins 8 to 15, is unconnected and driven low by the whole-list
write.

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | Awinic AW9523B, 16-pin I2C IO expander and LED driver, P0 bank pins 0 to 7 | Awinic AW9523B datasheet |
| Address | `16#58` (AD0 and AD1 low; the family answers `16#58..16#5B`) | Awinic AW9523B datasheet; default address of `gpio_exp_config`; `docs/ic/aw9523b.md` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| LEDs | eight LEDs on pins 0 to 7, each from 3V3 through a series resistor to the pin; a low pin lights its LED | this example's wiring; P0 powers up open-drain (`docs/ic/aw9523b.md`) |
| P1 bank | pins 8 to 15, unconnected, driven low by the whole-list write | this example's wiring |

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
