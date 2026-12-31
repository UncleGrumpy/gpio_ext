<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# hc164_leds

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: eight LEDs on a
TI SN74HC164 shift register, with one lit LED shifted along them. The example
writes the start pattern at pin 0 and then prints the pin and the whole
eight-entry pattern every 150 ms:

    pin 0 lit: [high,low,low,low,low,low,low,low]
    pin 1 lit: [low,high,low,low,low,low,low,low]

## The wiring

The 74HC164 is an 8-bit shift register without an output latch (TI SN74HC164
datasheet SCLS115G): the outputs move as the bits shift, so a write is visible
on all pins during the transfer. The driver sends the whole shadow byte MSB
first on every drive, so the byte the example writes is the complete state of the
eight pins. The example shifts the lit LED by driving the lit pin low and the next
pin high with `write/3`.

| Fact | Value | Source |
| --- | --- | --- |
| Shift register | TI SN74HC164, one chip | TI SN74HC164 datasheet SCLS115G; `docs/ic/hc164.md` |
| `data` | GPIO 25 (this example's choice to change) | TI SN74HC164 pin A; the line number is this example's choice |
| `clk` | GPIO 26 (this example's choice to change) | TI SN74HC164 pin CLK; the line number is this example's choice |
| `clr` | not configured; the breakout ties CLR high | TI SN74HC164 pin CLR is active low; wiring is this example's |
| B input | the breakout ties B high or to the `data` line | `docs/ic/hc164.md`; the A and B AND gate makes either wiring work |
| LEDs | eight, QA..QH | this example's wiring |
| Pin order | pin n is bit n, pin 0 is bit 0 | `docs/ic/hc164.md` |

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
