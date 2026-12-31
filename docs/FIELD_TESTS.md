<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->
# Field tests

The host suite runs the drivers against stand-ins, not against a chip. A driver is only proven
once it has started a tree over the real part on a board and answered reads and writes from it,
so this checklist records which supported ICs have been through hardware and which have not.
Tick an IC after such a run, and write the board and the date beside the mark.

## The checklist

The atoms are `gpio_exp:ic_list/0`'s, grouped by the driver module that serves them.

### `gpio_exp_pca9554`

- [ ] `pca9554`
- [ ] `pca9554a`
- [ ] `tca6408`
- [ ] `tca9554`

### `gpio_exp_pca9555`

- [ ] `pca9555`
- [ ] `tca9535`
- [ ] `tca9555`
- [ ] `xl9555`

### `gpio_exp_pcf857x`

- [ ] `pcf8574`
- [ ] `pcf8574a`
- [ ] `pcf8575`

### `gpio_exp_mcp230xx`

- [ ] `mcp23008`
- [ ] `mcp23017`
- [ ] `mcp23018`

### `gpio_exp_pi4io`

- [x] `pi4ioe5v6408` — the M5Stack Tab 5, the pair at `16#43` and `16#44`; several level
      meanings measured on the board (2026-12)

### `gpio_exp_aw9523`

- [ ] `aw9523b`

### `gpio_exp_ch32v003`

- [ ] `ch32v003`

### `gpio_exp_ch422g`

- [ ] `ch422g`

### `gpio_exp_tca8418`

- [ ] `tca8418`

### `gpio_exp_hc595`

- [ ] `hc595`

### `gpio_exp_hc164`

- [ ] `hc164`

### `gpio_exp_hc165`

- [ ] `hc165`

### `gpio_exp_hc40xx`

- [ ] `hc4051`
- [ ] `hc4067`

### `gpio_exp_hc138`

- [ ] `hc138`
