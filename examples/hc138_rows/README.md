<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# hc138_rows

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: the outputs of a
TI SN74HC138 3-to-8 decoder, with the one low output walked over the eight pins.
The example prints the start state, then each pin and the decoder outputs every
500 ms:

    start state: [low,high,high,high,high,high,high,high]
    pin 0 low
    outputs: [low,high,high,high,high,high,high,high]
    pin 1 low
    outputs: [high,low,high,high,high,high,high,high]

## The wiring

The 74HC138 is a 3-to-8 decoder (TI SN74HC138 datasheet): the binary number on
C B A, with A the least significant bit, selects the one output Yn that is low,
and the other seven outputs are high. `write(Name, N, low)` selects N; writing
another pin low moves the low output, because the address lines pick the one low
output. Writing one output high while no other is low would need an enable line,
which the library does not configure. The three address lines are the only lines the
library configures; the enable pins are the board's business, tied for always-on use
on the breakout.

| Fact | Value | Source |
| --- | --- | --- |
| Decoder | TI SN74HC138, eight outputs Y0..Y7 | TI SN74HC138 datasheet; `docs/ic/hc138.md` |
| `a` | GPIO 16 (this example's choice to change) | TI SN74HC138 pin A, address bit 0; the line number is this example's choice |
| `b` | GPIO 17 (this example's choice to change) | TI SN74HC138 pin B, address bit 1; the line number is this example's choice |
| `c` | GPIO 18 (this example's choice to change) | TI SN74HC138 pin C, address bit 2; the line number is this example's choice |
| Enable pins | tied for always-on on the breakout and not configurable | this example's wiring; `docs/ic/hc138.md` |
| Outputs | exactly one of Y0..Y7 is low at a time, the other seven high | TI SN74HC138 datasheet; `docs/ic/hc138.md` |
| Pin order | pin n is output Yn | `docs/ic/hc138.md` |

## Has not run on hardware

The example is verified to compile, pack and run on a host build of AtomVM against stand-ins for the
`i2c` and `gpio` modules; the board run is pending. Check the flash offset in `rebar.config` against
the target's partition table before flashing.

## Building

With the library built locally, through the `_checkouts` symlink:

```sh
mkdir -p _checkouts
ln -sfn ../../.. _checkouts/gpio_exp
rebar3 compile
rebar3 atomvm packbeam
```

For information about how to build and flash this application, see the
[`atomvm_rebar3_plugin`](https://github.com/atomvm/atomvm_rebar3_plugin) Github repository.
