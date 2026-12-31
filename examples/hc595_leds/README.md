<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# hc595_leds

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: sixteen LEDs on
two chained TI SN74HC595 shift registers, with one lit LED walked along them.
The example clears the register with `write/2`, then drives one LED lit at a time by
writing the whole sixteen-entry list each cycle and prints the pin number and the level
list every 100 ms:

    pin 0 lit: [high,low,low,low,low,low,low,low,low,low,low,low,low,low,low]
    pin 1 lit: [low,high,low,low,low,low,low,low,low,low,low,low,low,low,low,low]

## The wiring

The 74HC595 is an 8-bit shift register with an output latch (TI SN74HC595
datasheet SCLS041J): data shifts in on `ser` at each rising edge of `srclk`, and a
rising edge of `rclk` transfers the shifted pattern to the outputs. With `chips => 2`,
the second chip's serial input hangs off the first chip's `QH'` output, so the two
chips shift as one 16-bit register and one `rclk` pulse latches both.

| Fact | Value | Source |
| --- | --- | --- |
| Shift register | TI SN74HC595, two chips chained by `chips => 2` | TI SN74HC595 datasheet SCLS041J; `docs/ic/hc595.md` |
| Chip chain | the second chip's SER hangs off the first chip's QH' | this example's wiring |
| `ser` | GPIO 13 (this example's choice to change) | TI SN74HC595 pin SER; the line number is this example's choice |
| `srclk` | GPIO 12 (this example's choice to change) | TI SN74HC595 pin SRCK; the line number is this example's choice |
| `rclk` | GPIO 14 (this example's choice to change) | TI SN74HC595 pin RCK; the line number is this example's choice |
| `srclr` | GPIO 11 (this example's choice to change) | TI SN74HC595 pin SRCLR; the line number is this example's choice |
| `oe` | not configured; the breakout ties OE low for always-on outputs | TI SN74HC595 pin G is active low; wiring is this example's |
| LEDs | sixteen, QA..QH of chip 0 and chip 1 | this example's wiring |
| Pin order | pin n is bit n, chip n div 8, pin 0 is QA of chip 0 | `docs/ic/hc595.md` |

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
