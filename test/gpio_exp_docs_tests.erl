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

%% Holds every module under `src/` to the project's documentation rules: a module
%% doc, and a doc string on every export and every exported type.
%%
%% `module_info/1` lists every function of the compiled module as exported; the
%% exports that count are the ones the source declares, which the abstract code
%% keeps.

-module(gpio_exp_docs_tests).

-include_lib("eunit/include/eunit.hrl").

%% The entry point the eunit transform generates for the module.
-spec test() -> ok | {error, term()}.

-spec documentation_test_() -> [tuple()].
documentation_test_() ->
    [
        {"documentation of " ++ atom_to_list(Module), fun() -> check_module(Module) end}
     || Module <- modules()
    ].

-spec modules() -> [module()].
modules() ->
    [
        list_to_atom(filename:rootname(filename:basename(Path)))
     || Path <- filelib:wildcard("src/*.erl")
    ].

-spec check_module(module()) -> ok.
check_module(Module) ->
    Source = lists:concat(["src/", Module, ".erl"]),
    {ok, {Module, Chunks}} = beam_lib:chunks(gpio_exp_test:beam_path(Module), [
        documentation, abstract_code
    ]),
    {documentation, {docs_v1, _Anno, _Lang, _Format, ModuleDoc, _Metadata, Entries}} =
        lists:keyfind(documentation, 1, Chunks),
    {abstract_code, {raw_abstract_v1, Forms}} = lists:keyfind(abstract_code, 1, Chunks),

    ?assertNotEqual(none, ModuleDoc, Source ++ " has no module doc"),
    ?assertNotEqual(hidden, ModuleDoc, Source ++ " hides its module doc"),

    Kinds = [function, type, callback, callback_type],
    Missing = [
        Key
     || {{Kind, _Name, _Arity} = Key, _EntryAnno, _Signature, Doc, _Meta} <- Entries,
        lists:member(Kind, Kinds),
        Doc =:= none orelse Doc =:= hidden
    ],
    ?assertEqual([], Missing, Source ++ " has undocumented entries"),

    Exports = lists:append([Functions || {attribute, _Line, export, Functions} <- Forms]),
    ExportedTypes = lists:append([Types || {attribute, _Line, export_type, Types} <- Forms]),
    Documented = [
        {Name, Arity}
     || {{function, Name, Arity}, _EntryAnno, _Sig, _Doc, _Meta} <- Entries
    ],
    DocumentedTypes = [
        {Name, Arity}
     || {{type, Name, Arity}, _EntryAnno, _Sig, _Doc, _Meta} <- Entries
    ],
    ?assertEqual([], Exports -- Documented, Source ++ " exports functions without a doc entry"),
    ?assertEqual(
        [], ExportedTypes -- DocumentedTypes, Source ++ " exports types without a doc entry"
    ).
