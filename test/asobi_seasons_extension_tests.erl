-module(asobi_seasons_extension_tests).

-include_lib("eunit/include/eunit.hrl").

manifest_test_() ->
    {setup, fun load_apps/0, [
        fun info_names_the_extension/0,
        fun check_accepts_this_extension/0,
        fun validate_accepts_the_declared_set/0,
        fun owns_claims_the_seasons_table/0,
        fun seasons_is_not_a_core_reserved_table/0,
        fun sup_specs_are_valid/0,
        fun sup_starts_the_manager/0,
        fun the_extraction_left_nothing_behind_in_core/0,
        fun this_extension_ships_no_migration/0
    ]}.

load_apps() ->
    _ = application:load(asobi),
    _ = application:load(asobi_seasons),
    ok.

info_names_the_extension() ->
    ?assertEqual(#{name => seasons, extension_version => 1}, asobi_seasons_extension:info()).

%% The same function `rebar3 asobi check` runs. If this fails the build gate
%% fails, and a boot would raise from inside Nova's route compilation.
check_accepts_this_extension() ->
    {ok, Extensions} = asobi_extensions:check(),
    ?assertMatch(
        [#{app := asobi_seasons, name := seasons}],
        [E || #{app := asobi_seasons} = E <- Extensions]
    ).

validate_accepts_the_declared_set() ->
    {ok, Extensions} = asobi_extensions:check(),
    ?assertEqual(ok, asobi_extensions:validate(Extensions)).

owns_claims_the_seasons_table() ->
    Owns = asobi_seasons_extension:owns(),
    ?assertEqual([asobi_season:table()], maps:get(tables, Owns)),
    ?assertEqual([tables], maps:keys(Owns)).

%% The load-bearing assertion of the whole extraction. Core derives its
%% reserved tables from its own kura_schema modules, so `seasons` is claimable
%% only because core no longer has a schema for it. Put one back and this
%% fails here rather than at a customer's boot.
seasons_is_not_a_core_reserved_table() ->
    #{tables := Reserved} = asobi_extension_reserved:namespaces(),
    ?assertNot(lists:member(asobi_season:table(), Reserved)).

sup_specs_are_valid() ->
    ?assertEqual(ok, supervisor:check_childspecs(asobi_seasons_extension:sup())).

sup_starts_the_manager() ->
    [#{id := Id, start := Start}] = asobi_seasons_extension:sup(),
    ?assertEqual(asobi_seasons_manager, Id),
    ?assertEqual({asobi_seasons_manager, start_link, []}, Start),
    ?assert(erlang:function_exported(asobi_seasons_manager, start_link, 0)).

%% asobi_sup used to start asobi_season_manager and core used to carry the
%% schema. Both are gone; if a merge puts either back, core supervises a
%% duplicate of this extension's process.
the_extraction_left_nothing_behind_in_core() ->
    {ok, Modules} = application:get_key(asobi, modules),
    ?assertNot(lists:member(asobi_season_manager, Modules)),
    ?assertEqual([], [M || M <- Modules, M =:= asobi_season]),
    {ok, {_Flags, Children}} = asobi_sup:init([]),
    ?assertEqual([], [S || S <- Children, child_id(S) =:= asobi_season_manager]).

child_id(#{id := Id}) -> Id;
child_id({Id, _Start, _Restart, _Shutdown, _Type, _Modules}) -> Id.

%% Not an oversight. The CREATE TABLE is asobi's and has run against live
%% databases; shipping a second one here would fail on every existing
%% deployment and on every fresh one, because core's runs too.
this_extension_ships_no_migration() ->
    {ok, Modules} = application:get_key(asobi_seasons, modules),
    ?assertEqual([], [M || M <- Modules, is_migration(M)]).

is_migration(Module) ->
    case atom_to_list(Module) of
        [$m, D | _] when D >= $0, D =< $9 -> true;
        _ -> false
    end.
