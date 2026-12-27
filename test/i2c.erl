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

%% Stand-in for the AtomVM built-in `i2c` module, with the same exports.
%%
%% It models devices as register files. A test puts bytes at
%% `{Bus, Address, Register}` with `set_reg/4` and reads them back with `reg/3`
%% or `regs/4`. A register holds a byte, or the whole answer of a register that
%% replies with several bytes, such as the word and CRC of a fuel gauge. A
%% multi-byte transfer starts at one register and the register pointer advances
%% by one for each byte the register did not answer, and a write lands in the
%% same register file. Every call is logged in order; `calls/0` and `calls/1`
%% return the log.
%% What a real device does on its own is injected with `set_error/2`, per device
%% or per register: an error, a short read, or a raise; `fail/3` does the same
%% for a fixed number of transfers. `open/1` returns a new bus handle unless
%% `set_open_result/1` decided otherwise.
%%
%% Like the ESP32 module, `open/1` opens the bus with the port driver, or with
%% the NIFs when the parameters hold `{use_nif, true}`, and every other function
%% takes the NIF path when the handle has the shape the NIFs return, and the
%% port driver's otherwise. The two fail differently, and so does the double: on
%% a bus the port driver has closed, a call answers `{error, noproc}`, as
%% `port:call/2` does on a port that is gone; on a bus the NIFs have closed, it
%% raises `badarg`. `set_nif_available/1` models a VM built without the NIFs:
%% `open/1` then raises `undef`.
%%
%% The parameters are checked as the ESP32 driver checks them: `scl`, `sda` and
%% `clock_speed_hz` have to be there, `peripheral` is 0 or 1, and with the NIFs
%% `send_timeout_ms` is a number of milliseconds or `infinity`. The deprecated
%% parameter names and the string form of `peripheral` are not modelled.
%%
%% The table belongs to the process that called `reset/0`, so that process has
%% to stay alive for as long as the double is used.

-module(i2c).

-export([
    open/1,
    close/1,
    begin_transmission/2,
    write_byte/2,
    write_bytes/2,
    end_transmission/1,
    read_bytes/3,
    read_bytes/4,
    write_bytes/3,
    write_bytes/4
]).
%% The entry points of the NIFs, as the ESP32 module exports them.
-export([
    open_nif/1,
    close_nif/1,
    read_bytes_nif/2,
    write_bytes_nif/2,
    begin_transmission_nif/2,
    end_transmission_nif/1,
    enqueue_write_bytes_nif/2
]).
%% Controlling the double from a test.
-export([
    reset/0,
    set_reg/4,
    reg/3,
    regs/4,
    set_error/2,
    fail/3,
    clear_errors/0,
    set_open_result/1,
    set_open_result/2,
    on_close/1,
    set_nif_available/1,
    opened/0,
    calls/0,
    calls/1
]).

-define(TABLE, gpio_exp_i2c_double).
%% The shape of a handle the NIFs return, as the ESP32 module matches it.
-define(I2C_RSRC, {'$i2c', _Resource, _Ref}).

-define(DEFAULT_SEND_TIMEOUT_MS, 500).

-type variant() :: nif | port.

%%%=============================================================================
%%% The interface the library uses
%%%=============================================================================

-spec open([term()]) -> term().
open(Params) ->
    log(open, [Params]),
    case ets:lookup(?TABLE, open_result) of
        [{_, Result}] ->
            raise(Result);
        [{_, Result, 1}] ->
            true = ets:delete(?TABLE, open_result),
            raise(Result);
        [{_, Result, Times}] ->
            true = ets:update_element(?TABLE, open_result, {3, Times - 1}),
            raise(Result);
        [] ->
            case proplists:get_value(use_nif, Params) of
                true -> ?MODULE:open_nif(Params);
                _ -> open_with_port_driver(Params)
            end
    end.

-spec close(term()) -> ok | {error, term()}.
close(Bus) ->
    log(close, [Bus]),
    dispatch(Bus, close_nif, [Bus], close).

-spec begin_transmission(term(), 0..127) -> ok | {error, term()}.
begin_transmission(Bus, Address) ->
    log(begin_transmission, [Bus, Address]),
    dispatch(Bus, begin_transmission_nif, [Bus, Address], {begin_transmission, Address}).

-spec write_byte(term(), byte()) -> ok | {error, term()}.
write_byte(Bus, Byte) when is_integer(Byte), 0 =< Byte, Byte =< 255 ->
    log(write_byte, [Bus, Byte]),
    dispatch(Bus, enqueue_write_bytes_nif, [Bus, <<Byte:8>>], {write_byte, Byte}).

-spec write_bytes(term(), binary()) -> ok | {error, term()}.
write_bytes(Bus, Bytes) ->
    log(write_bytes, [Bus, Bytes]),
    dispatch(Bus, enqueue_write_bytes_nif, [Bus, Bytes], {write_bytes, Bytes}).

-spec end_transmission(term()) -> ok | {error, term()}.
end_transmission(Bus) ->
    log(end_transmission, [Bus]),
    dispatch(Bus, end_transmission_nif, [Bus], end_transmission).

-spec read_bytes(term(), 0..127, non_neg_integer()) -> {ok, binary()} | {error, term()}.
read_bytes(Bus, Address, Count) ->
    log(read_bytes, [Bus, Address, Count]),
    dispatch(Bus, read_bytes_nif, [Bus, {Address, Count}], {read_bytes, Address, Count}).

-spec read_bytes(term(), 0..127, non_neg_integer(), non_neg_integer()) ->
    {ok, binary()} | {error, term()}.
read_bytes(Bus, Address, Register, Count) ->
    log(read_bytes, [Bus, Address, Register, Count]),
    dispatch(
        Bus,
        read_bytes_nif,
        [Bus, {Address, Count, Register}],
        {read_bytes, Address, Count, Register}
    ).

-spec write_bytes(term(), 0..127, binary() | byte()) -> ok | {error, term()}.
write_bytes(Bus, Address, BinOrInt) ->
    log(write_bytes, [Bus, Address, BinOrInt]),
    dispatch(Bus, write_bytes_nif, [Bus, {Address, BinOrInt}], {write_bytes, Address, BinOrInt}).

-spec write_bytes(term(), 0..127, non_neg_integer(), binary() | byte()) -> ok | {error, term()}.
write_bytes(Bus, Address, Register, BinOrInt) ->
    log(write_bytes, [Bus, Address, Register, BinOrInt]),
    dispatch(
        Bus,
        write_bytes_nif,
        [Bus, {Address, BinOrInt, Register}],
        {write_bytes, Address, BinOrInt, Register}
    ).

%%%=============================================================================
%%% The entry points of the NIFs
%%%=============================================================================

-spec open_nif([term()]) -> term().
open_nif(Params) ->
    available(),
    validate(nif, Params),
    Bus = {'$i2c', {resource, erlang:unique_integer([monotonic])}, make_ref()},
    true = ets:insert_new(?TABLE, {{open, Bus}, {nif, Params}}),
    Bus.

-spec close_nif(term()) -> ok | {error, term()}.
close_nif(Bus) ->
    nif(Bus, fun() -> shut(Bus) end).

-spec begin_transmission_nif(term(), 0..127) -> ok | {error, term()}.
begin_transmission_nif(Bus, Address) ->
    nif(Bus, fun() -> transfer(Bus, Address, 0, fun nothing/3, []) end).

-spec enqueue_write_bytes_nif(term(), binary()) -> ok | {error, term()}.
enqueue_write_bytes_nif(Bus, Bytes) ->
    nif(Bus, fun() -> transfer(Bus, 0, 0, fun nothing/3, [Bytes]) end).

-spec end_transmission_nif(term()) -> ok | {error, term()}.
end_transmission_nif(Bus) ->
    nif(Bus, fun() -> transfer(Bus, 0, 0, fun nothing/3, []) end).

-spec read_bytes_nif(
    term(), {0..127, non_neg_integer()} | {0..127, non_neg_integer(), non_neg_integer()}
) ->
    {ok, binary()} | {error, term()}.
read_bytes_nif(Bus, {Address, Count, Register}) ->
    nif(Bus, fun() -> transfer(Bus, Address, Register, fun read/4, [Count]) end);
read_bytes_nif(Bus, {Address, Count}) ->
    read_bytes_nif(Bus, {Address, Count, 0}).

-spec write_bytes_nif(
    term(), {0..127, binary() | byte()} | {0..127, binary() | byte(), non_neg_integer()}
) ->
    ok | {error, term()}.
write_bytes_nif(Bus, {Address, Data, Register}) ->
    nif(Bus, fun() -> transfer(Bus, Address, Register, fun write/4, [Data]) end);
write_bytes_nif(Bus, {Address, Data}) ->
    write_bytes_nif(Bus, {Address, Data, 0}).

%%%=============================================================================
%%% Controlling the double
%%%=============================================================================

-spec reset() -> ok.
reset() ->
    case ets:info(?TABLE) of
        undefined -> ok;
        _ -> ets:delete(?TABLE)
    end,
    _ = ets:new(?TABLE, [named_table, public, ordered_set]),
    ok.

%% Puts bytes at `Register`: a byte, or all that the register answers with.
-spec set_reg(term(), 0..127, non_neg_integer(), byte() | binary()) -> ok.
set_reg(Bus, Address, Register, Data) when is_integer(Data), 0 =< Data, Data =< 255 ->
    set_reg(Bus, Address, Register, <<Data:8>>);
set_reg(Bus, Address, Register, Data) when is_binary(Data) ->
    store(Bus, Address, Register, Data).

%% The first byte a register answers with, 0 when no test has set one.
-spec reg(term(), 0..127, non_neg_integer()) -> byte().
reg(Bus, Address, Register) ->
    case held(Bus, Address, Register) of
        <<Byte, _Rest/binary>> -> Byte;
        <<>> -> 0
    end.

%% What a read of `Count` bytes starting at `Register` returns: all that the
%% register answers with, then what the next registers answer with, and one
%% zero byte for each register that answers with nothing.
-spec regs(term(), 0..127, non_neg_integer(), non_neg_integer()) -> binary().
regs(Bus, Address, Register, Count) ->
    regs(Bus, Address, Register, Count, []).

-spec regs(term(), 0..127, non_neg_integer(), non_neg_integer(), [binary()]) -> binary().
regs(_Bus, _Address, _Register, 0, Answered) ->
    list_to_binary(lists:reverse(Answered));
regs(Bus, Address, Register, Count, Answered) ->
    Held =
        case held(Bus, Address, Register) of
            <<>> -> <<0>>;
            Bytes -> Bytes
        end,
    Take = min(byte_size(Held), Count),
    <<Taken:Take/binary, _Rest/binary>> = Held,
    regs(Bus, Address, Register + 1, Count - Take, [Taken | Answered]).

-spec held(term(), 0..127, non_neg_integer()) -> binary().
held(Bus, Address, Register) ->
    case ets:lookup(?TABLE, {reg, Bus, Address, Register}) of
        [{_, Bytes}] -> Bytes;
        [] -> <<>>
    end.

%% Makes every transfer to a device (`Spec` is `{Bus, Address}`) or every
%% transfer starting at one of its registers (`{Bus, Address, Register}`) return
%% `Result`, or raise when `Result` is `{raise, Class, Reason}`.
-spec set_error({term(), 0..127} | {term(), 0..127, non_neg_integer()}, term()) -> ok.
set_error(Spec, Result) ->
    true = ets:insert(?TABLE, {{error, Spec}, {Result, infinity}}),
    ok.

%% Like `set_error/2`, but for the next `Times` transfers only.
-spec fail({term(), 0..127} | {term(), 0..127, non_neg_integer()}, term(), pos_integer()) -> ok.
fail(Spec, Result, Times) ->
    true = ets:insert(?TABLE, {{error, Spec}, {Result, Times}}),
    ok.

-spec clear_errors() -> ok.
clear_errors() ->
    true = ets:match_delete(?TABLE, {{error, '_'}, '_'}),
    ok.

%% What `open/1` returns instead of a bus handle; `undefined` restores the
%% default.
-spec set_open_result(term()) -> ok.
set_open_result(undefined) ->
    true = ets:delete(?TABLE, open_result),
    ok;
set_open_result(Result) ->
    true = ets:insert(?TABLE, {open_result, Result}),
    ok.

%% What `open/1` returns instead of a bus handle for the first `Times` opens, after
%% which opens work as they would. Keyed apart from `set_open_result/1`; `reset/0`
%% clears both.
-spec set_open_result(term(), pos_integer()) -> ok.
set_open_result(Result, Times) ->
    true = ets:insert(?TABLE, {open_result, Result, Times}),
    ok.

%% Makes every close of a bus report `{i2c_closed, Bus}` to `Pid`, until the
%% table is reset.
-spec on_close(pid()) -> ok.
on_close(Pid) ->
    true = ets:insert(?TABLE, {close_listener, Pid}),
    ok.

%% Whether the NIFs are in the VM, as `CONFIG_AVM_ENABLE_I2C_RESOURCE_NIFS`
%% decides on a device. They are, until a test says otherwise.
-spec set_nif_available(boolean()) -> ok.
set_nif_available(true) ->
    true = ets:delete(?TABLE, nif_available),
    ok;
set_nif_available(false) ->
    true = ets:insert(?TABLE, {nif_available, false}),
    ok.

%% The buses that are open: each with the variant that opened it and the
%% parameters it was opened with.
-spec opened() -> [{term(), variant(), [term()]}].
opened() ->
    [
        {Bus, Variant, Params}
     || {{open, Bus}, {Variant, Params}} <- ets:match_object(?TABLE, {{open, '_'}, '_'})
    ].

%% Every call in order, as `{Function, Arguments}`.
-spec calls() -> [{atom(), [term()]}].
calls() ->
    [Entry || {{call, _}, Entry} <- ets:match_object(?TABLE, {{call, '_'}, '_'})].

%% The arguments of every call to one function, in order.
-spec calls(atom()) -> [[term()]].
calls(Function) ->
    [Args || {F, Args} <- calls(), F =:= Function].

%%%=============================================================================
%%% Internals: the two paths
%%%=============================================================================

%% Sends a call on its way, as the ESP32 module does: a handle of the shape the
%% NIFs return goes to the NIF named, anything else to the port driver.
-spec dispatch(term(), atom(), [term()], term()) -> term().
dispatch(?I2C_RSRC, Nif, Args, _Request) ->
    apply(?MODULE, Nif, Args);
dispatch(Bus, _Nif, _Args, Request) ->
    port_call(Bus, Request).

%% Opens the bus with the port driver, which returns a port. No port can be
%% made on the host, so the handle is a tuple that neither path mistakes for
%% its own.
-spec open_with_port_driver([term()]) -> term().
open_with_port_driver(Params) ->
    validate(port, Params),
    Bus = {i2c_port, erlang:unique_integer([monotonic]), make_ref()},
    true = ets:insert_new(?TABLE, {{open, Bus}, {port, Params}}),
    Bus.

%% Runs a call through the port driver, as `port:call/2` does: a port that is
%% gone answers `{error, noproc}`, and a term that is no port raises `badarg`.
-spec port_call(term(), term()) -> term().
port_call({i2c_port, _, _} = Bus, Request) ->
    case kind(Bus) of
        port -> handle(Bus, Request);
        _ -> {error, noproc}
    end;
port_call(_NotAPort, _Request) ->
    erlang:error(badarg).

%% Runs a call through the NIFs, which raise `badarg` when the handle is not a
%% bus they opened and still hold.
-spec nif(term(), fun(() -> A)) -> A.
nif(Bus, Call) ->
    case kind(Bus) of
        nif -> Call();
        _ -> erlang:error(badarg)
    end.

%% Which variant holds `Bus` open, or `closed` when none does.
-spec kind(term()) -> variant() | closed.
kind(Bus) ->
    case ets:lookup(?TABLE, {open, Bus}) of
        [{_, {Variant, _Params}}] -> Variant;
        [] -> closed
    end.

-spec handle(term(), term()) -> term().
handle(Bus, close) ->
    shut(Bus);
handle(Bus, {begin_transmission, Address}) ->
    transfer(Bus, Address, 0, fun nothing/3, []);
handle(Bus, {write_byte, Byte}) ->
    transfer(Bus, 0, 0, fun nothing/3, [Byte]);
handle(Bus, {write_bytes, Bytes}) ->
    transfer(Bus, 0, 0, fun nothing/3, [Bytes]);
handle(Bus, end_transmission) ->
    transfer(Bus, 0, 0, fun nothing/3, []);
handle(Bus, {read_bytes, Address, Count}) ->
    transfer(Bus, Address, 0, fun read/4, [Count]);
handle(Bus, {read_bytes, Address, Count, Register}) ->
    transfer(Bus, Address, Register, fun read/4, [Count]);
handle(Bus, {write_bytes, Address, BinOrInt}) ->
    transfer(Bus, Address, 0, fun write/4, [BinOrInt]);
handle(Bus, {write_bytes, Address, BinOrInt, Register}) ->
    transfer(Bus, Address, Register, fun write/4, [BinOrInt]).

-spec shut(term()) -> ok.
shut(Bus) ->
    true = ets:delete(?TABLE, {open, Bus}),
    case ets:lookup(?TABLE, close_listener) of
        [{_, Pid}] -> Pid ! {i2c_closed, Bus};
        [] -> ok
    end,
    ok.

%% The parameters the ESP32 driver insists on, for either variant or for the
%% NIFs alone.
-spec validate(variant(), [term()]) -> ok.
validate(Variant, Params) ->
    [
        case proplists:get_value(Key, Params) of
            Value when is_integer(Value) -> ok;
            _ -> erlang:error(badarg)
        end
     || Key <- [scl, sda, clock_speed_hz]
    ],
    peripheral(proplists:get_value(peripheral, Params)),
    send_timeout(Variant, proplists:get_value(send_timeout_ms, Params, ?DEFAULT_SEND_TIMEOUT_MS)).

-spec peripheral(term()) -> ok.
peripheral(undefined) ->
    ok;
peripheral(Number) when is_integer(Number), 0 =< Number, Number =< 1 ->
    ok;
peripheral(_Other) ->
    erlang:error(badarg).

%% Only the NIFs bound a transfer by `send_timeout_ms`, so only they object to it.
-spec send_timeout(variant(), term()) -> ok.
send_timeout(nif, infinity) ->
    ok;
send_timeout(nif, Ms) when is_integer(Ms), 0 =< Ms ->
    ok;
send_timeout(nif, _Other) ->
    erlang:error(badarg);
send_timeout(port, _Ms) ->
    ok.

%% The NIFs are in the VM unless a test took them out. Without them the stub
%% runs, and on AtomVM it raises `undef`.
-spec available() -> ok.
available() ->
    case lookup(nif_available) of
        false -> erlang:error(undef);
        _ -> ok
    end.

-spec store(term(), 0..127, non_neg_integer(), binary()) -> ok.
store(Bus, Address, Register, Bytes) when Bytes =/= <<>> ->
    _ = ets:insert(?TABLE, {{reg, Bus, Address, Register}, Bytes}),
    ok.

-spec read(term(), 0..127, non_neg_integer(), non_neg_integer()) -> {ok, binary()}.
read(Bus, Address, Register, Count) ->
    {ok, regs(Bus, Address, Register, Count)}.

-spec write(term(), 0..127, non_neg_integer(), byte() | binary()) -> ok.
write(Bus, Address, Register, Data) when is_integer(Data) ->
    store(Bus, Address, Register, <<Data:8>>);
write(Bus, Address, Register, Data) ->
    store(Bus, Address, Register, Data).

%% A transfer that carries nothing to the device.
-spec nothing(term(), 0..127, non_neg_integer()) -> ok.
nothing(_Bus, _Address, _Register) ->
    ok.

%% Runs one transfer on a bus that is open: an injected result wins over the
%% register file.
-spec transfer(term(), 0..127, non_neg_integer(), fun((term(), 0..127, non_neg_integer()) -> A), [
    term()
]) ->
    A | {error, term()}.
transfer(Bus, Address, Register, Fun, Extra) ->
    case injected(Bus, Address, Register) of
        undefined -> apply(Fun, [Bus, Address, Register | Extra]);
        Result -> raise(Result)
    end.

-spec injected(term(), 0..127, non_neg_integer()) -> term().
injected(Bus, Address, Register) ->
    case take({Bus, Address, Register}) of
        undefined -> take({Bus, Address});
        Result -> Result
    end.

%% The result injected for a device or register, counting a limited one down.
-spec take({term(), 0..127} | {term(), 0..127, non_neg_integer()}) -> term().
take(Spec) ->
    Key = {error, Spec},
    case ets:lookup(?TABLE, Key) of
        [{_, {Result, infinity}}] ->
            Result;
        [{_, {Result, 1}}] ->
            ets:delete(?TABLE, Key),
            Result;
        [{_, {Result, Left}}] when is_integer(Left), Left > 1 ->
            true = ets:insert(?TABLE, {Key, {Result, Left - 1}}),
            Result;
        [] ->
            undefined
    end.

-spec lookup(term()) -> term().
lookup(Key) ->
    case ets:lookup(?TABLE, Key) of
        [{_, Value}] -> Value;
        [] -> undefined
    end.

-spec log(atom(), [term()]) -> true.
log(Function, Args) ->
    Count = ets:update_counter(?TABLE, calls, {2, 1}, {calls, 0}),
    ets:insert(?TABLE, {{call, Count}, {Function, Args}}).

%% Returns an injected result, or raises when it says so.
-spec raise(term()) -> term().
raise({raise, error, Reason}) -> erlang:error(Reason);
raise({raise, exit, Reason}) -> erlang:exit(Reason);
raise({raise, throw, Reason}) -> throw(Reason);
raise(Result) -> Result.
