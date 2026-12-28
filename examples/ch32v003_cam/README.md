<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# ch32v003_cam

An [AtomVM](https://github.com/atomvm/AtomVM) example for the
[`gpio_exp`](https://github.com/UncleGrumpy/gpio_exp) library: it turns on the audio
power and amplifier of a Waveshare ESP32-S3-CAM through its CH32V003 expander and
prints the expander report on the serial console.

The example starts the library with `board => waveshare_s3_cam`, writes pin 6
(`audio_power`) and pin 4 (`amp_enable`) high, prints `report/1` with every pin's state
and function, and reprints it every 10 s:

    report: {ok,#{0 => #{state => low, function => undefined}, ...}}

The CH32V003 cannot be read back, so the report's states are the driver's shadow. The
board map names only pins 4 and 6, so every other pin's function is `undefined`. The
I2C bus lines are this example's choice; change them to match your board.

## The wiring

The pin functions are the header's, sourced from the bring-up notes of 2026-12. The
vendor firmware's own pin comments are copied from another board and are not
trustworthy.

| Fact | Value | Source |
| --- | --- | --- |
| Board | Waveshare ESP32-S3-CAM, `board => waveshare_s3_cam` | `include/pin_function_map.hrl` |
| Expander | WCH CH32V003 running Waveshare's expander firmware at `16#24`, fixed | bring-up notes (2026-12); `docs/ic/ch32v003.md` |
| I2C bus | SDA GPIO 21, SCL GPIO 22, 100000 Hz | this example's choice; change to your board's |
| Pin 4 | `amp_enable` | bring-up notes (2026-12) |
| Pin 6 | `audio_power` | bring-up notes (2026-12) |
| Other pins | unnamed, function `undefined` (0 to 3 and 5 and 7) | bring-up notes (2026-12) |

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
