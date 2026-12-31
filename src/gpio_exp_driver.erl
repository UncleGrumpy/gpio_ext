%%
%% Copyright (c) 2026 <winford@object.stream>
%% All rights reserved.
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%     http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.
%%
%%
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later
%%

-module(gpio_exp_driver).

-moduledoc """
The contract that every IO expander driver implements.

A driver is one module that knows one IO expander IC or IC family. It is what a new IC
adds to the library. The device state machine of `m:gpio_exp_device` runs one
driver per expander and calls it at eleven points: once to start it, then to read the
actual pin levels, the driven levels, the directions, the pulls and the polarity
inversions, and to drive pins, and to change directions, pulls and polarity inversions.
Everything the device process adds around that - the supervision, the tracked and unknown
states, the name the expander is called by - is the same for every IC, so a new IC is a
new driver module, one line in the registry of `m:gpio_exp_config`, and nothing
else. The device checks a driver's exports with `check/1` of this module before its first
call.

A driver:

- declares `-behaviour(gpio_exp_driver)`;
- implements every callback of this module;
- talks I2C only through `m:gpio_exp_i2c`, one register operation at a time;
- keeps the output state of an IC that cannot be read back in the state its `init/1`
  returned, and writes the whole register each time;
- for an IC whose output state the chip holds, reads the registers and changes one
  register at a time, in the glitch-free order its module documents: the output latch
  first, then the pin off its high-impedance state, then the direction;
- answers `{error, unsupported}` from a callback its IC has no hardware for;
- never raises on purpose: a device that does not answer is an `{error, Reason}`, not a
  crash.

## Two kinds of IC

| | IC holds its output state | IC cannot be read back |
| --- | --- | --- |
| `reads_back/0` | `true` | `false` |
| `init/1` | reads the registers, checks the device answers, writes nothing | checks the device answers with one write or read |
| State after `init/1` | `tracked` | `unknown`, until the first drive |
| Drives | read-modify-write, latch first | the whole register, from the shadow |

`init/1` of a driver whose IC can be read never writes: starting the library must not
glitch a pin that other firmware left driven. Only an IC whose registers cannot be read
back is written at start, when its vendor firmware needs the write to work at all.

A level, a direction, a pull or a polarity a driver cannot know is `unknown` in its
answer, per pin: an output left floating, a shadow lost to a restart, a pin the IC cannot
read at all. The device state machine passes such an answer on as it is; it decides
nothing about single pins.
""".
%% Functions called from external modules
-export([check/1, fold_pins/3]).
-export_type([direction/0, env/0, level/0, pin/0, polarity/0, pull/0, state/0]).

-doc """
The private state of a driver, whatever its `init/1` returned.
""".
-type state() :: term().

-doc """
The environment a driver is started with: the bus to talk to, as `gpio_exp_i2c:open/1`
returned or as the caller handed over; the 7-bit device address; the GPIO lines; the
number of chained chips; the number of pins the IC has; and the `initial` level bitmap of
the configuration. `address` is there for I2C expanders only, and `lines` and `chips`
for GPIO-driven ones.
""".
-type env() :: #{
    bus => term(),
    address => 0..127,
    lines => #{atom() => term()},
    chips => pos_integer(),
    pins => pos_integer(),
    initial => non_neg_integer()
}.

-doc """
A pin of the expander, counted from zero.
""".
-type pin() :: non_neg_integer().

-doc """
A pin level: low or high.
""".
-type level() :: 0 | 1.

-doc """
The direction of a pin.
""".
-type direction() :: input | output.

-doc """
The pull a pin has, when its IC has pull-ups or pull-downs.
""".
-type pull() :: none | up | down.

-doc """
Whether a pin inverts the levels it reads.
""".
-type polarity() :: normal | inverted.

-doc """
Prepares the device and returns the driver's state.

It runs once, when the device state machine is started, and again after every restart. A
driver checks that its device is here - one read for an IC that answers reads, one write
for one that does not - prepares whatever its pins need, and returns `{error, Reason}`
when the device does not answer. `init/1` of a driver whose IC can be read back never
writes to the IC.
""".
-callback init(Env :: env()) -> {ok, State :: state()} | {error, Reason :: term()}.

-doc """
Whether the IC holds its output state where the driver can read it back.

`true` for an IC with an output latch or port register the driver can read, `false` for
one whose written levels only its own process can know. The device state machine starts in
`tracked` when this is `true`, and in `unknown` until the first successful drive when it
is `false`.
""".
-callback reads_back() -> boolean().

-doc """
Reads the actual level of every pin, pin 0 first.

This is the level the pin has, driven or not. A pin whose level the IC cannot report is
`unknown` in its place: an output left in its high-impedance state, a pin of a write-only
port. An IC that answers no reads at all answers `unknown` for every pin.
""".
-callback levels(State :: state()) ->
    {ok, [level() | unknown]} | {error, Reason :: term()}.

-doc """
Reads the level every pin is driven to, pin 0 first.

For an IC whose output state can be read back this is the output latch; for one that
cannot, the shadow of the device process, `unknown` for every pin until the first drive
has written the register.
""".
-callback driven(State :: state()) ->
    {ok, [level() | unknown]} | {error, Reason :: term()}.

-doc """
Reads the direction of every pin, pin 0 first.

A quasi-bidirectional IC without a direction register reports the direction its state
derives from the levels it drives: a pin driven low is an output, a pin left high is an
input. A direction the driver cannot know yet is `unknown`.
""".
-callback directions(State :: state()) ->
    {ok, [direction() | unknown]} | {error, Reason :: term()}.

-doc """
Reads the pull of every pin, pin 0 first.

`{error, unsupported}` for an IC without pull-ups or pull-downs.
""".
-callback pulls(State :: state()) ->
    {ok, [pull() | unknown]} | {error, Reason :: term()}.

-doc """
Reads the polarity inversion of every pin, pin 0 first.

`{error, unsupported}` for an IC without a polarity register.
""".
-callback polarity(State :: state()) ->
    {ok, [polarity() | unknown]} | {error, Reason :: term()}.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output.

The driver may be given several pins at once; they all get the same level. For an IC whose
output state the chip holds, the driver changes only the pins given, read-modify-write, in
the glitch-free order its module documents, so the other pins keep their levels across
warm reboots and when other code shares the chip. For an IC that cannot be read back the
driver writes the whole register from its shadow, which starts at the `initial` bitmap of
the configuration. Writing a pin answers `{ok, NewState}` only once the IC has accepted
it.
""".
-callback drive(Pins :: [pin()], Level :: level(), State :: state()) ->
    {ok, NewState :: state()} | {error, Reason :: term()}.

-doc """
Makes every pin of `Pins` an input or an output.

Making a pin an output does not choose its level: the pin takes the level its output
latch already holds, the power-on latch until `drive/3` writes it. The PI4IOE5V6408
alone holds the output driver off until `drive/3` runs, so there the driven level is
`unknown` until then. On a quasi-bidirectional IC, whose only strong drive is low,
`output` means the pin is driven low.
""".
-callback set_directions(Pins :: [pin()], Direction :: direction(), State :: state()) ->
    {ok, NewState :: state()} | {error, Reason :: term()}.

-doc """
Gives every pin of `Pins` the pull `Pull`.

`{error, unsupported}` for an IC without pull-ups or pull-downs, and for a direction its
IC has no resistor for.
""".
-callback set_pulls(Pins :: [pin()], Pull :: pull(), State :: state()) ->
    {ok, NewState :: state()} | {error, Reason :: term()}.

-doc """
Makes every pin of `Pins` invert, or stop inverting, the levels it reads.

`{error, unsupported}` for an IC without a polarity register.
""".
-callback set_polarity(Pins :: [pin()], P :: polarity(), State :: state()) ->
    {ok, NewState :: state()} | {error, Reason :: term()}.

-doc """
Checks that `Driver` exports every callback of the behaviour.

Answers `ok` when it does, and `{error, {bad_driver, Driver, Missing}}` with the
callbacks it lacks otherwise. The device state machine asks this before it calls a
driver, so a driver that lacks a callback is refused as `{error, {unavailable,
{bad_driver, ...}}}` instead of failing with an `undef` error at its first use. The
question names this module, which is what keeps a behaviour module - a module no
other module calls a function of - in an image Packbeam prunes.
""".
-spec check(Driver :: module()) -> ok | {error, {bad_driver, module(), [{atom(), arity()}]}}.
check(Driver) ->
    code:ensure_loaded(Driver),
    Missing = [
        {F, A}
     || {F, A} <- ?MODULE:behaviour_info(callbacks),
        not erlang:function_exported(Driver, F, A)
    ],
    case Missing of
        [] -> ok;
        Missing -> {error, {bad_driver, Driver, Missing}}
    end.

-doc """
Sets or clears every pin of `Pins` in `Word` to `Value`, and answers the new word.

It is the read-modify-write bit fold every driver that changes some pins of a word
shares: `0` clears the pins' bits and `1` sets them, every other bit untouched.
""".
-spec fold_pins([non_neg_integer()], 0 | 1, non_neg_integer()) -> non_neg_integer().
fold_pins(Pins, Value, Word) ->
    lists:foldl(
        fun
            (Pin, Acc) when Value =:= 0 -> Acc band bnot (1 bsl Pin);
            (Pin, Acc) -> Acc bor (1 bsl Pin)
        end,
        Word,
        Pins
    ).
