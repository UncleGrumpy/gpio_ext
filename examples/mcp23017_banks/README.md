<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# mcp23017_banks

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it counts on the output
bank of a Microchip MCP23017 and reads its pulled-up input bank, printing on the
serial console. The example starts the library, makes bank A (pins 0 to 7) outputs
with a binary counting pattern through `write/2`, makes bank B (pins 8 to 15) inputs
with pull-ups through `set_pin_pull/3`, and inverts the polarity of pin 8 through
`set_active/3`. It prints the pulls of bank B and the active level of pin 8 once, then
every 500 ms drives the next count, reads bank B, and prints both:

    bank B pulls: [{ok,up},{ok,up},{ok,up},{ok,up},{ok,up},{ok,up},{ok,up},{ok,up}]
    pin 8 active level: {ok,low}
    count 0, bank B: [{ok,low},{ok,high},{ok,high},{ok,high},
                      {ok,high},{ok,high},{ok,high},{ok,high}]

`write/2` names every pin of the expander and makes each of them an output, so after
each whole-list write the example calls `set_direction/2` to make bank B inputs
again. Pin 8's inverted polarity means its `read/2` answer is opposite to the level on
the pin: with its pull-up it reads `low`. The MCP23017 has pull-ups only; `set_pin_pull/3`
with `down` or `none` answers `{error, unsupported}`.

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | Microchip MCP23017, 16-bit I2C IO expander, GPA0 to GPA7 pins 0 to 7 and GPB0 to GPB7 pins 8 to 15 | Microchip MCP23017 datasheet |
| Address | `16#20` (address pins low; the family answers `16#20..16#27`) | Microchip MCP23017 datasheet; default address of `gpio_exp_config` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| Bank A | pins 0 to 7, eight LEDs each through a series resistor to GND | this example's wiring; high lights each LED |
| Bank B | pins 8 to 15, inputs with their pull-ups enabled; pin 8 polarity inverted | this example's wiring; pull-ups and polarity are the chip's (`docs/ic/mcp23017.md`) |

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
