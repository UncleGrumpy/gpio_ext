<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# ch422g_outputs

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it drives and reads the
bidirectional pins of a WCH CH422G breakout and drives its output-only pins, printing
on the serial console.

The CH422G has twelve pins at the fixed address `16#24`: pins 0 to 7 are
bidirectional, driven and readable, while pins 8 to 11 are outputs only,
open-drain-capable, never readable, and `set_direction/3` on one of them answers
`{error, unsupported}` (WCH CH422DS1 datasheet, register table; `docs/ic/ch422g.md`).
The written levels live in the driver's shadow because the write registers cannot be
read back. The example starts the library, drives a pattern on pins 0 to 7 with
`write/2` - which takes all twelve pins, so the four output-only pins are named in the
same list - and drives pins 8 to 11 one by one with `write/3`. It prints the
`{error, unsupported}` answer of `set_direction/3` on pin 9 and `report/1`. Then every
500 ms it makes pins 0 to 7 outputs, drives a count on them, reads them back while
they are outputs (the answer is the driven shadow), makes them inputs one pin at a
time with `set_direction/3`, and reads their actual levels:

    set_direction pin 9 input: {error,unsupported}
    count 0 driven: {ok,[low,low,low,low,low,low,low,low,undefined,undefined,undefined,undefined]}
    count 0 input: {ok,[low,high,low,high,low,high,low,high,
                        undefined,undefined,undefined,undefined]}

`set_direction/2` with the whole twelve-pin list is refused by the driver: the list
must name all twelve pins, and a direction list naming pins 8 to 11 answers
`{error, unsupported}`.

## The wiring

| Fact | Value | Source |
| --- | --- | --- |
| Expander | WCH CH422G, 12-pin I2C IO expander, pins 0 to 7 bidirectional and 8 to 11 output-only | WCH CH422DS1 datasheet, version 2; `docs/ic/ch422g.md` |
| Address | `16#24` (the WR-SET address; WR-OC, RD-IO and WR-IO follow from it), fixed | WCH CH422DS1 datasheet, version 2; `docs/ic/ch422g.md`; default address of `gpio_exp_config` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice, an ESP32 devkit's usual I2C pins; change to your board's |
| Pins 0 to 7 | bidirectional; driven as outputs, then read as inputs (connect to 3V3 or GND to vary the input levels) | WCH CH422DS1 datasheet, version 2; `docs/ic/ch422g.md` |
| Pins 8 to 11 | outputs only, open-drain-capable, never readable | WCH CH422DS1 datasheet, version 2; `docs/ic/ch422g.md` |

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
