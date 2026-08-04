-module(asobi_seasons_SUITE).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

-export([all/0, init_per_suite/1, end_per_suite/1, init_per_testcase/2]).
-export([
    migration_apps_includes_this_extension/1,
    the_table_exists_without_a_migration_of_our_own/1,
    schedule_defaults_to_upcoming/1,
    schedule_rejects_an_inverted_window/1,
    advance_activates_when_the_start_passes/1,
    advance_ends_when_the_end_passes/1,
    advance_is_idempotent/1,
    advance_leaves_a_future_season_alone/1,
    current_reads_the_active_season/1,
    config_reads_one_key_from_the_active_season/1,
    upcoming_is_soonest_first/1,
    history_is_most_recent_first_and_bounded/1,
    time_remaining_counts_down_and_floors_at_zero/1,
    the_manager_advances_on_demand/1
]).

-define(DAY, 86400000).

all() ->
    [
        migration_apps_includes_this_extension,
        the_table_exists_without_a_migration_of_our_own,
        schedule_defaults_to_upcoming,
        schedule_rejects_an_inverted_window,
        advance_activates_when_the_start_passes,
        advance_ends_when_the_end_passes,
        advance_is_idempotent,
        advance_leaves_a_future_season_alone,
        current_reads_the_active_season,
        config_reads_one_key_from_the_active_season,
        upcoming_is_soonest_first,
        history_is_most_recent_first_and_bounded,
        time_remaining_counts_down_and_floors_at_zero,
        the_manager_advances_on_demand
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(telemetry),
    {ok, _} = application:ensure_all_started(kura_postgres),
    ok = load(asobi),
    ok = load(asobi_seasons),
    {ok, Applied} = kura_migrator:migrate(asobi_repo),
    [{applied, Applied} | Config].

end_per_suite(Config) ->
    Config.

init_per_testcase(_Case, Config) ->
    _ = asobi_repo:delete_all(kura_query:from(asobi_season)),
    Config.

load(App) ->
    case application:load(App) of
        ok -> ok;
        {error, {already_loaded, App}} -> ok
    end.

%%====================================================================
%% Migrations
%%====================================================================

%% kura asks the repo which extra applications carry migrations, and
%% asobi_repo answers with the installed extension set. This application is in
%% it even though it has nothing to run: discovery is by manifest, not by
%% whether an application happens to own a migration.
migration_apps_includes_this_extension(_Config) ->
    ?assert(lists:member(asobi_seasons, asobi_repo:migration_apps())).

%% The point of the extraction's one hazard. `seasons` is owned here and
%% created by asobi, so a suite that boots only asobi + asobi_seasons and
%% migrates must still find the table.
the_table_exists_without_a_migration_of_our_own(_Config) ->
    Now = erlang:system_time(millisecond),
    {ok, _} = asobi_seasons:schedule(window(Now, Now + ?DAY)),
    ?assertMatch({ok, [_]}, asobi_repo:all(kura_query:from(asobi_season))),
    {ok, Modules} = application:get_key(asobi_seasons, modules),
    ?assertEqual([], [M || M <- Modules, lists:prefix("m20", atom_to_list(M))]).

%%====================================================================
%% Scheduling
%%====================================================================

schedule_defaults_to_upcoming(_Config) ->
    Now = erlang:system_time(millisecond),
    {ok, Season} = asobi_seasons:schedule(window(Now + ?DAY, Now + 2 * ?DAY)),
    ?assertEqual(~"upcoming", maps:get(status, Season)).

schedule_rejects_an_inverted_window(_Config) ->
    Now = erlang:system_time(millisecond),
    ?assertMatch({error, _}, asobi_seasons:schedule(window(Now + ?DAY, Now))).

%%====================================================================
%% The lifecycle
%%====================================================================

advance_activates_when_the_start_passes(_Config) ->
    {ok, #{id := Id}} = asobi_seasons:schedule(window(1000, 5000)),
    ?assertEqual(#{activated => [], ended => []}, asobi_seasons:advance(999)),
    ?assertEqual(#{activated => [Id], ended => []}, asobi_seasons:advance(1000)),
    ?assertMatch({ok, #{id := Id}}, asobi_seasons:current()).

advance_ends_when_the_end_passes(_Config) ->
    {ok, #{id := Id}} = asobi_seasons:schedule(window(1000, 5000)),
    _ = asobi_seasons:advance(1000),
    ?assertEqual(#{activated => [], ended => [Id]}, asobi_seasons:advance(5000)),
    ?assertEqual({error, no_active_season}, asobi_seasons:current()),
    ?assertMatch([#{id := Id}], asobi_seasons:history()).

%% The manager ticks once a minute forever. A second tick past the same
%% boundary must move nothing, or every tick would rewrite every row.
advance_is_idempotent(_Config) ->
    {ok, #{id := Id}} = asobi_seasons:schedule(window(1000, 5000)),
    ?assertEqual(#{activated => [Id], ended => []}, asobi_seasons:advance(2000)),
    ?assertEqual(#{activated => [], ended => []}, asobi_seasons:advance(2000)),
    ?assertEqual(#{activated => [], ended => [Id]}, asobi_seasons:advance(9000)),
    ?assertEqual(#{activated => [], ended => []}, asobi_seasons:advance(9000)).

advance_leaves_a_future_season_alone(_Config) ->
    {ok, _} = asobi_seasons:schedule(window(10000, 20000)),
    ?assertEqual(#{activated => [], ended => []}, asobi_seasons:advance(9999)),
    ?assertMatch([#{status := ~"upcoming"}], asobi_seasons:upcoming()).

%%====================================================================
%% Reading
%%====================================================================

current_reads_the_active_season(_Config) ->
    ?assertEqual({error, no_active_season}, asobi_seasons:current()),
    {ok, #{id := Id}} = asobi_seasons:schedule(window(1000, 5000)),
    _ = asobi_seasons:advance(1000),
    {ok, Season} = asobi_seasons:current(),
    ?assertEqual(Id, maps:get(id, Season)),
    ?assertEqual(~"active", maps:get(status, Season)).

config_reads_one_key_from_the_active_season(_Config) ->
    ?assertEqual(undefined, asobi_seasons:config(~"theme")),
    Params = (window(1000, 5000))#{config => #{~"theme" => ~"spring"}},
    {ok, _} = asobi_seasons:schedule(Params),
    _ = asobi_seasons:advance(1000),
    ?assertEqual(~"spring", asobi_seasons:config(~"theme")),
    ?assertEqual(undefined, asobi_seasons:config(~"absent")).

upcoming_is_soonest_first(_Config) ->
    {ok, #{id := Late}} = asobi_seasons:schedule(window(9000, 10000)),
    {ok, #{id := Soon}} = asobi_seasons:schedule(window(3000, 4000)),
    ?assertEqual([Soon, Late], [maps:get(id, S) || S <- asobi_seasons:upcoming()]).

history_is_most_recent_first_and_bounded(_Config) ->
    Ids = [
        begin
            {ok, #{id := Id}} = asobi_seasons:schedule(window(N * 100, N * 100 + 50)),
            Id
        end
     || N <- lists:seq(1, 5)
    ],
    _ = asobi_seasons:advance(100000),
    ?assertEqual(lists:reverse(Ids), [maps:get(id, S) || S <- asobi_seasons:history()]),
    ?assertEqual(2, length(asobi_seasons:history(2))).

time_remaining_counts_down_and_floors_at_zero(_Config) ->
    ?assertEqual(infinity, asobi_seasons:time_remaining()),
    {ok, _} = asobi_seasons:schedule(window(1000, 5000)),
    _ = asobi_seasons:advance(1000),
    ?assertEqual(3000, asobi_seasons:time_remaining(2000)),
    %% Past ends_at but before the next tick: the row is still `active`.
    ?assertEqual(0, asobi_seasons:time_remaining(9000)).

%%====================================================================
%% The process
%%====================================================================

the_manager_advances_on_demand(_Config) ->
    Now = erlang:system_time(millisecond),
    {ok, #{id := Id}} = asobi_seasons:schedule(window(Now - 1000, Now + ?DAY)),
    {ok, Pid} = asobi_seasons_manager:start_link(),
    try
        ?assertEqual(#{activated => [Id], ended => []}, asobi_seasons_manager:check_now())
    after
        unlink(Pid),
        exit(Pid, shutdown)
    end,
    ?assertMatch({ok, #{id := Id}}, asobi_seasons:current()).

%%====================================================================
%% Helpers
%%====================================================================

window(StartsAt, EndsAt) ->
    #{
        name => iolist_to_binary(io_lib:format("season-~b", [StartsAt])),
        starts_at => StartsAt,
        ends_at => EndsAt
    }.
