<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# hc165_buttons

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: sixteen buttons on
two chained TI SN74HC165 parallel-in shift registers, read every 100 ms and
printed. The example reads the whole expander with `read/1` and prints the sixteen-entry
level list each cycle:

    buttons: [high,high,high,low,high,high,high,high,high,high,high,high,high,high,high,high]

## The wiring

The 74HC165 is an 8-bit parallel-in/serial-out shift register (TI SN74HC165
datasheet SCLS116H): a low pulse on `load` samples the inputs into the register,
and rising edges of `clk` shift the captured bits out of `QH` toward the MCU on
the `data` line. With `chips => 2`, the second chip's serial output feeds the
first chip's serial input, so one `load` line samples all sixteen inputs and the read
shifts all sixteen bits through the one `data` line.

| Fact | Value | Source |
| --- | --- | --- |
| Shift register | TI SN74HC165, two chips chained by `chips => 2` | TI SN74HC165 datasheet SCLS116H; `docs/ic/hc165.md` |
| Chip chain | the second chip's serial output QH feeds the first chip's serial input SER | this example's wiring |
| `data` | GPIO 27 (this example's choice to change) | TI SN74HC165 QH output; the line number is this example's choice |
| `clk` | GPIO 26 (this example's choice to change) | TI SN74HC165 pin CLK; the line number is this example's choice |
| `load` | GPIO 14 (this example's choice to change) | TI SN74HC165 `load` (parallel load); the line number is this example's choice |
| `clk_inh` | tied low on the breakout and not configurable | `docs/ic/hc165.md` |
| Buttons | sixteen, each closes its input to GND with the chip's inputs pulled up | this example's wiring |
| Pin order | pin n is input `n`, pin 0 is input A, pin 7 is input H of chip 0 | `docs/ic/hc165.md` |

A pressed button pulls its input low; a released input reads high.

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
