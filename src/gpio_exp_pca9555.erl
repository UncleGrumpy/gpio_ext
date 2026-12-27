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

-module(gpio_exp_pca9555).

-moduledoc """
The driver of the 16-bit PCA953x expanders: the NXP PCA9555, the TI TCA9555 and their
clones, the Xinluda XL9555 among them.

The family shares one 8-command register set over addresses `16#20` to `16#27` (the
A0 to A2 pins), two bytes per register pair, port 0 for pins 0 to 7 and port 1 for
pins 8 to 15:

| Register | Meaning | Power-on |
|---|---|---|
| `16#00`, `16#01` | input port 0 / 1, the actual pin levels | - |
| `16#02`, `16#03` | output port 0 / 1, the latch | `16#FF` |
| `16#04`, `16#05` | polarity inversion, 1 = inverted | `16#00` |
| `16#06`, `16#07` | configuration, 1 = input, 0 = output | `16#FF` |

Every pin powers up as an input with its latch high; the family has no pull
resistors, so `pulls/1` and `set_pulls/3` answer `{error, unsupported}`.

All access is one byte per port, never a two-byte burst: the register pointer is
written before every access, which is what the clone parts answer as surely as the
originals. Driving a pin is a read-modify-write of the latch (the latch is readable,
so other pins keep their levels across warm reboots and shared chips) followed by the
configuration bit cleared - latch first, then direction, so the pin never glitches.
A pin made an output drives the level its output latch already holds, the power-on
latch until `drive/3` writes it; an input floats.

`init/1` reads input port 0 once to check the device answers, and writes nothing.
""".
-behaviour(gpio_exp_driver).

-export([
    directions/1,
    driven/1,
    drive/3,
    init/1,
    levels/1,
    polarity/1,
    pulls/1,
    reads_back/0,
    set_directions/3,
    set_polarity/3,
    set_pulls/3
]).

%% The register of a port: one byte per port, port 0 for pins 0..7, port 1 for
%% pins 8..15.
-define(REG_INPUT(Port), 16#00 + Port).
-define(REG_LATCH(Port), 16#02 + Port).
-define(REG_POLARITY(Port), 16#04 + Port).
-define(REG_CONFIG(Port), 16#06 + Port).

-doc """
The IC reads its output latch back: the device state machine starts `tracked`.
""".
-spec reads_back() -> boolean().
reads_back() ->
    true.

-doc """
Checks the device is here with one read of input port 0, and remembers the pin count.
Writes nothing.
""".
-spec init(gpio_exp_driver:env()) -> {ok, map()} | {error, term()}.
init(#{bus := Bus, address := Address, pins := Pins}) ->
    case gpio_exp_i2c:read_reg(Bus, Address, ?REG_INPUT(0)) of
        {ok, _Byte} -> {ok, #{bus => Bus, address => Address, pins => Pins}};
        {error, _} = Error -> Error
    end.

-doc """
Reads the actual level of every pin from the two input ports, port 0 first.
""".
-spec levels(map()) -> {ok, [0 | 1]} | {error, term()}.
levels(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_two(Bus, Address, ?REG_INPUT(0), ?REG_INPUT(1)) of
        {ok, Low, High} ->
            {ok, [bit_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the level every pin is driven to from the latches, gated by the configuration:
an input pin has no driven level and answers `unknown`.
""".
-spec driven(map()) -> {ok, [0 | 1 | unknown]} | {error, term()}.
driven(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_two(Bus, Address, ?REG_LATCH(0), ?REG_LATCH(1)) of
        {ok, LowOut, HighOut} ->
            case read_two(Bus, Address, ?REG_CONFIG(0), ?REG_CONFIG(1)) of
                {ok, LowDir, HighDir} ->
                    {ok, [
                        driven_of(Bit, LowOut, HighOut, LowDir, HighDir)
                     || Bit <- lists:seq(0, Pins - 1)
                    ]};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the direction of every pin from the configuration registers.
""".
-spec directions(map()) -> {ok, [input | output]} | {error, term()}.
directions(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_two(Bus, Address, ?REG_CONFIG(0), ?REG_CONFIG(1)) of
        {ok, LowDir, HighDir} ->
            {ok, [dir_of(Bit, LowDir, HighDir) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Answers `{error, unsupported}`: the family has no pull resistors.
""".
-spec pulls(map()) -> {error, unsupported}.
pulls(_State) ->
    {error, unsupported}.

-doc """
Reads the polarity inversion of every pin from the polarity registers.
""".
-spec polarity(map()) -> {ok, [normal | inverted]} | {error, term()}.
polarity(#{bus := Bus, address := Address, pins := Pins}) ->
    case read_two(Bus, Address, ?REG_POLARITY(0), ?REG_POLARITY(1)) of
        {ok, Low, High} ->
            {ok, [pol_of(Bit, Low, High) || Bit <- lists:seq(0, Pins - 1)]};
        {error, _} = Error ->
            Error
    end.

-doc """
Drives every pin of `Pins` to `Level` and makes each of them an output: per port, the
latch is read, changed in the requested pins' bits and written back, and then the
configuration bit is cleared the same way - latch first, then direction.
""".
-spec drive([non_neg_integer()], 0 | 1, map()) -> {ok, map()} | {error, term()}.
drive(Pins, Level, State) ->
    case per_port(Pins, fun rmw_latch/3, [Level, State]) of
        ok ->
            case per_port(Pins, fun clear_config/3, [State]) of
                ok -> {ok, State};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Makes every pin of `Pins` an input or an output, per port, by a read-modify-write of
the configuration registers. A pin made an output drives the level its output latch
already holds, the power-on latch until `drive/3` writes it; an input floats.
""".
-spec set_directions([non_neg_integer()], input | output, map()) ->
    {ok, map()} | {error, term()}.
set_directions(Pins, input, State) ->
    case per_port(Pins, fun set_config/3, [State]) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end;
set_directions(Pins, output, State) ->
    case per_port(Pins, fun clear_config/3, [State]) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

-doc """
Answers `{error, unsupported}`: the family has no pull resistors.
""".
-spec set_pulls([non_neg_integer()], none | up | down, map()) -> {error, unsupported}.
set_pulls(_Pins, _Pull, _State) ->
    {error, unsupported}.

-doc """
Makes every pin of `Pins` invert, or stop inverting, the levels it reads, per port,
by a read-modify-write of the polarity registers.
""".
-spec set_polarity([non_neg_integer()], normal | inverted, map()) ->
    {ok, map()} | {error, term()}.
set_polarity(Pins, inverted, State) ->
    case per_port(Pins, fun set_polarity_reg/3, [State]) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end;
set_polarity(Pins, normal, State) ->
    case clear_polarity(Pins, State) of
        ok -> {ok, State};
        {error, _} = Error -> Error
    end.

%%%=============================================================================
%%% Internal private functions
%%%=============================================================================

%% @private
%% Runs `Fun(Port, Pins, Extra)` once per port the pins of `Pins` touch, port 0
%% first, and fails at the first error.
-spec per_port([non_neg_integer()], fun((0 | 1, [non_neg_integer()], [term()]) -> term()), [
    term()
]) ->
    ok | {error, term()}.
per_port(Pins, Fun, Extra) ->
    {Low, High} = split_ports(Pins),
    case run_port(0, Low, Fun, Extra) of
        ok -> run_port(1, High, Fun, Extra);
        {error, _} = Error -> Error
    end.

%% @private
-spec run_port(0 | 1, [non_neg_integer()], fun((0 | 1, [non_neg_integer()], [term()]) -> term()), [
    term()
]) ->
    ok | {error, term()}.
run_port(_Port, [], _Fun, _Extra) ->
    ok;
run_port(Port, Pins, Fun, Extra) ->
    Fun(Port, Pins, Extra).

%% @private
%% The pins of each port, in pin order.
-spec split_ports([non_neg_integer()]) -> {[non_neg_integer()], [non_neg_integer()]}.
split_ports(Pins) ->
    {[Pin || Pin <- Pins, Pin < 8], [Pin - 8 || Pin <- Pins, Pin >= 8]}.

%% @private
%% Read-modify-writes the latch of one port.
-spec rmw_latch(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
rmw_latch(Port, Pins, [Level, #{bus := Bus, address := Address}]) ->
    rmw(Bus, Address, ?REG_LATCH(Port), Pins, Level).

%% @private
%% Clears the configuration bits of one port, making its pins outputs.
-spec clear_config(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
clear_config(Port, Pins, [#{bus := Bus, address := Address}]) ->
    rmw(Bus, Address, ?REG_CONFIG(Port), Pins, 0).

%% @private
%% Sets the configuration bits of one port, making its pins inputs.
-spec set_config(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
set_config(Port, Pins, [#{bus := Bus, address := Address}]) ->
    rmw(Bus, Address, ?REG_CONFIG(Port), Pins, 1).

%% @private
%% Sets the polarity bits of one port, inverting its pins.
-spec set_polarity_reg(0 | 1, [non_neg_integer()], [term()]) -> ok | {error, term()}.
set_polarity_reg(Port, Pins, [#{bus := Bus, address := Address}]) ->
    rmw(Bus, Address, ?REG_POLARITY(Port), Pins, 1).

%% @private
%% Clears the polarity bits of the ports the pins touch.
-spec clear_polarity([non_neg_integer()], map()) -> ok | {error, term()}.
clear_polarity(Pins, #{bus := Bus, address := Address}) ->
    {Low, High} = split_ports(Pins),
    case clear_regs(Bus, Address, ?REG_POLARITY(0), Low) of
        ok -> clear_regs(Bus, Address, ?REG_POLARITY(1), High);
        {error, _} = Error -> Error
    end.

%% @private
%% Read-modify-writes one register of one port: read, change the pins' bits, write.
-spec rmw(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()], 0 | 1) ->
    ok | {error, term()}.
rmw(Bus, Address, Register, Pins, Value) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register) of
        {ok, Old} ->
            gpio_exp_i2c:write_reg(
                Bus, Address, Register, gpio_exp_driver:fold_pins(Pins, Value, Old)
            );
        {error, _} = Error ->
            Error
    end.

%% @private
%% Clears the pins' bits of one register; no read when the pin list is empty.
-spec clear_regs(gpio_exp_i2c:bus(), byte(), byte(), [non_neg_integer()]) ->
    ok | {error, term()}.
clear_regs(_Bus, _Address, _Register, []) ->
    ok;
clear_regs(Bus, Address, Register, Pins) ->
    rmw(Bus, Address, Register, Pins, 0).

%% @private
%% Reads two one-byte registers, port 0's first.
-spec read_two(gpio_exp_i2c:bus(), byte(), byte(), byte()) ->
    {ok, byte(), byte()} | {error, term()}.
read_two(Bus, Address, Register0, Register1) ->
    case gpio_exp_i2c:read_reg(Bus, Address, Register0) of
        {ok, Low} ->
            case gpio_exp_i2c:read_reg(Bus, Address, Register1) of
                {ok, High} -> {ok, Low, High};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

%% @private
-spec bit_of(non_neg_integer(), byte(), byte()) -> 0 | 1.
bit_of(Bit, Low, _High) when Bit < 8 ->
    case Low band (1 bsl Bit) of
        0 -> 0;
        _ -> 1
    end;
bit_of(Bit, _Low, High) ->
    case High band (1 bsl (Bit - 8)) of
        0 -> 0;
        _ -> 1
    end.

%% @private
%% The driven level of one pin: the latch bit when its configuration bit says
%% output, else unknown.
-spec driven_of(non_neg_integer(), byte(), byte(), byte(), byte()) -> 0 | 1 | unknown.
driven_of(Bit, LowOut, HighOut, LowDir, HighDir) ->
    IsOutput =
        case Bit < 8 of
            true -> (LowDir band (1 bsl Bit)) =:= 0;
            false -> (HighDir band (1 bsl (Bit - 8))) =:= 0
        end,
    case IsOutput of
        true -> bit_of(Bit, LowOut, HighOut);
        false -> unknown
    end.

%% @private
-spec dir_of(non_neg_integer(), byte(), byte()) -> input | output.
dir_of(Bit, LowDir, HighDir) ->
    case bit_of(Bit, LowDir, HighDir) of
        0 -> output;
        1 -> input
    end.

%% @private
-spec pol_of(non_neg_integer(), byte(), byte()) -> normal | inverted.
pol_of(Bit, Low, High) ->
    case bit_of(Bit, Low, High) of
        0 -> normal;
        1 -> inverted
    end.
