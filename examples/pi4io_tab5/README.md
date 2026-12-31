<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# pi4io_tab5

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it reads the
PI4IOE5V6408 expander pair of an M5Stack Tab 5 and prints its state on the serial
console. The `pi4ioe5v6408` has no default address in the library, so the
configuration gives both. The example is read-only on purpose: every other named
function on the board is a rail, a reset or a pulse that must not be toggled blindly.
It starts the library with `board => tab5`, prints `report/1` of both expanders and
`function/2` of one named pin of each - `wifi_antenna_select` on pin 0 of the `16#43`
chip and `charge_enable` on pin 7 of the `16#44` chip - and then reads
`headphone_detect` on pin 7 of the `16#43` chip every 1000 ms:

    headphone_detect: {ok,low}

`headphone_detect` is the only named input on any board of the library's header; high
means a jack is plugged in, low while the pin's pull-down has its way.

## The wiring

The pin functions are the header's, sourced from the M5Tab5-UserDemo factory firmware
(`m5stack_tab5.c`, fetched 2026-12-27); several level meanings were measured on a
Tab5 (2026-12). The bus lines are those of the library's Tab 5 example.

| Fact | Value | Source |
| --- | --- | --- |
| Board | M5Stack Tab 5, `board => tab5` | `include/pin_function_map.hrl` |
| Expander | Diodes PI4IOE5V6408 at `16#43` (ADDR low) | `include/pin_function_map.hrl`; `docs/ic/pi4ioe5v6408.md` |
| Expander | Diodes PI4IOE5V6408 at `16#44` (ADDR high) | `include/pin_function_map.hrl`; `docs/ic/pi4ioe5v6408.md` |
| I2C bus | SCL GPIO 32, SDA GPIO 31, 100000 Hz (the board's system bus) | `src/gpio_exp.erl` module doc; `README.md` Usage |
| `16#43` pin 0 | `wifi_antenna_select` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 1 | `amp_enable` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 2 | `ext_5v_power` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 3 | `none` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 4 | `lcd_reset` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 5 | `touch_reset` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 6 | `camera_reset` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#43` pin 7 | `headphone_detect` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27); measured on a Tab5 (2026-12) |
| `16#44` pin 0 | `c6_power` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#44` pin 1 | `none` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#44` pin 2 | `none` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#44` pin 3 | `usb_5v_power` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#44` pin 4 | `poweroff_pulse` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |
| `16#44` pin 5 | `quick_charge_enable`, active low | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27); measured on a Tab5 (2026-12) |
| `16#44` pin 6 | `usb_c_detect` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27); measured on a Tab5 (2026-12) |
| `16#44` pin 7 | `charge_enable` | M5Tab5-UserDemo `m5stack_tab5.c` (fetched 2026-12-27) |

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
