<!--
 Copyright 2026 <winford@object.stream>

 SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
-->

# Changelog
All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.0] - Unreleased

### Added
- drivers for the I2C IO expanders of AtomVM boards, one module per IC family:
    * `pi4ioe5v6408` for the Diodes PI4IOE5V6408, the pair of the M5Stack Tab5
    * `pca9554` and `pca9555` for the PCA953x families, the NXP, TI and Xinluda parts among them:
      `pca9554`, `pca9554a`, `tca9554`, `tca6408`, `pca9555`, `tca9555` and `xl9555`
    * `pcf857x` for the quasi-bidirectional PCF8574, PCF8574A and PCF8575
    * `mcp230xx` for the Microchip MCP23008, MCP23017 and MCP23018
    * `aw9523` for the Awinic AW9523B of the M5Stack CoreS3
    * `ch32v003` for a WCH CH32V003 running Waveshare's expander firmware
    * `ch422g` for the WCH CH422G of the Waveshare ESP32-S3 display boards
- drivers for the GPIO-driven chips, over the built-in `gpio` module on the lines the
  configuration names:
    * `hc595` for the TI SN74HC595, 74HCT595 and TPIC6B595
    * `hc164` for the TI SN74HC164 and 74HCT164
    * `hc165` for the TI SN74HC165 and 74HCT165, with chains through `chips`
    * `hc4051` and `hc4067` in one module, the common line read as a digital GPIO
    * `hc138` for the 3-to-8 decoder, one output low, for keyboard matrices and the like
- `include/pin_function_map.hrl`: the boards of the header, `tab5`, `tlora_pager` and
  `waveshare_s3_cam`, with their verified pin functions, `none` and `undefined`, and the `board`
  and `pin_functions` configuration keys
- the `gpio` transport key, the `lines` and `chips` expander keys, and mixed trees of I2C and
  GPIO-driven expanders
- the configuration parser and registry of `gpio_exp_config`: the configuration map
  validated once into records, the per-IC defaults of pins, addresses and initial bitmaps, and the
  registry that maps each `ic` atom to its driver module so a pruned AtomVM image keeps every
  driver
- one supervised device state machine per expander, `gpio_exp_device`, registered under its
  name, which knows whether the levels it drives are `tracked` or `unknown`, answers
  `{error, {unavailable, Why}}` for a driver that has never started, and retries it every
  `retry_ms`
- the bus owner, `gpio_exp_bus`, which opens, holds and closes the one bus of a tree, closes
  it whatever way the tree ends, and never closes a handle the caller gave
- the `i2c` configuration key accepts a bus the application opened, which the library keeps
  and never closes
- the public API of `gpio_exp`: `start_link/1` and `start/1` for the tree, `stop/1`, `ic_list/0`,
  `read/1,2` and `digital_read/2` for the levels (`high`/`low`/`undefined`; `0`/`1` from
  `digital_read/2`), `write/2,3` for the drives, `set_direction`/`get_direction`,
  `set_pin_pull`/`get_pull` (`floating` accepted for `none`), and `set_active`/`get_active`
  (`high`/`low`, the polarity register's meaning)
- `boards/0`, `report/1`, `function/1` and `function/2`: the board atoms, the state and function
  of every pin of one expander, and one pin's function or every pin's function
- the eunit test suite, which runs on the host against the stand-ins `test/i2c.erl` and
  `test/gpio.erl`, with the
  documentation test that holds every module to a module doc and a doc string on every export
- driving through the 74HC4051 and 74HC4067 - the MCU drives the common line, the selected
  channel carries it, one pin per drive
- Examples under `examples/`, one per driver family, each a rebar3 application that starts the
  library, drives or reads its chip and prints, with the wiring and every line or configuration
  value sourced in its README

### Changed
- `write/2` and `set_direction/2` answer `{error, unsupported}` up front for the 74HC138 and the
  two multiplexers, whose single connected channel makes a whole-expander call impossible
