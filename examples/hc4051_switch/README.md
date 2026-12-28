<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# hc4051_switch

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: the eight channels
of an onsemi MC74HC4051A/D multiplexer, read in one cycle and then each driven in
turn through the common line. The example prints one full read cycle at start,
then per cycle the driven read (high at the driven channel, `undefined` on the
seven disconnected ones), the channel release and a real read cycle:

    read cycle: [low,low,low,low,low,low,low,low]
    driving channel 0
    driven read: [high,undefined,undefined,undefined,undefined,undefined,undefined,undefined]
    released channel 0
    read cycle: [low,low,low,low,low,low,low,low]

## The wiring

The 74HC4051 connects one of eight channels X0..X7 to the common line Z
(onsemi MC74HC4051A/D datasheet): the binary number on C B A selects the channel,
with A the least significant bit, and a high enable turns every switch off. The driver
makes the selects and `enable` outputs and `common` an input, and a read cycle selects
each channel in turn and reads `common` once per channel: eight selects and eight reads.
Driving through the common line needs `common` to be an output-capable GPIO:
`write(Name, Channel, high)` selects the channel and drives `common`; while a drive is
on, `read(Name)` answers the driven shadow without touching any GPIO line.
`set_direction(Name, Channel, input)` ends a drive and the next read runs the real cycle
again.

| Fact | Value | Source |
| --- | --- | --- |
| Multiplexer | onsemi MC74HC4051A/D, eight channels X0..X7 | onsemi MC74HC4051A/D datasheet; `docs/ic/hc4051.md` |
| `s0` | GPIO 26 (this example's choice to change) | MC74HC4051A/D pin A, select bit 0; the line number is this example's choice |
| `s1` | GPIO 27 (this example's choice to change) | MC74HC4051A/D pin B, select bit 1; the line number is this example's choice |
| `s2` | GPIO 14 (this example's choice to change) | MC74HC4051A/D pin C, select bit 2; the line number is this example's choice |
| `enable` | GPIO 12 (this example's choice to change) | MC74HC4051A/D pin E, active-low enable; the line number is this example's choice |
| `common` | GPIO 25 (this example's choice to change), must be output-capable for the driving half | MC74HC4051A/D pin Z; the line number is this example's choice |
| Channel select | C B A as a binary number selects X0..X7, A the least significant bit | MC74HC4051A/D function table; `docs/ic/hc4051.md` |
| Enable | a high enable turns every switch off | MC74HC4051A/D datasheet; `docs/ic/hc4051.md` |

The 74HC4067 is the same driver with four selects and sixteen channels. Analog
reads through the multiplexer need `esp_adc`, which the library does not support
yet and may add later.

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
