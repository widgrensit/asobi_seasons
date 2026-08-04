-module(asobi_season_tests).

-include_lib("eunit/include/eunit.hrl").
-include_lib("kura/include/kura.hrl").

table_is_the_one_asobi_created_test() ->
    ?assertEqual(~"seasons", asobi_season:table()).

%% The column list has to match asobi's m20260412172429 exactly: this schema
%% describes a table it does not create, so a field asobi never added is a
%% runtime error rather than a migration away.
fields_match_the_migrated_columns_test() ->
    Names = [F#kura_field.name || F <- asobi_season:fields()],
    ?assertEqual(
        [id, name, starts_at, ends_at, status, config, ranked, rewards, inserted_at],
        Names
    ).

epoch_columns_are_bigints_test() ->
    Types = [{F#kura_field.name, F#kura_field.type} || F <- asobi_season:fields()],
    ?assertEqual({starts_at, bigint}, lists:keyfind(starts_at, 1, Types)),
    ?assertEqual({ends_at, bigint}, lists:keyfind(ends_at, 1, Types)).

a_valid_window_casts_test() ->
    ?assert((cast(#{}))#kura_changeset.valid).

name_is_required_test() ->
    CS = asobi_season:changeset(#{}, maps:remove(name, window())),
    ?assertNot(CS#kura_changeset.valid).

%% An inverted window would be activated and ended by the same tick, so
%% asobi_seasons:current/0 could never see it.
ends_at_before_starts_at_is_rejected_test() ->
    CS = cast(#{ends_at => 500}),
    ?assertNot(CS#kura_changeset.valid),
    ?assert(lists:keymember(ends_at, 1, CS#kura_changeset.errors)).

a_zero_length_window_is_rejected_test() ->
    ?assertNot((cast(#{ends_at => 1000}))#kura_changeset.valid).

an_unknown_status_is_rejected_test() ->
    ?assertNot((cast(#{status => ~"paused"}))#kura_changeset.valid).

every_declared_status_is_accepted_test() ->
    [?assert((cast(#{status => S}))#kura_changeset.valid) || S <- asobi_season:statuses()].

%% The manager writes only `status`, so a changeset over an existing row must
%% stay valid without the row's other fields being re-supplied.
status_alone_casts_over_an_existing_row_test() ->
    Row = maps:merge(window(), #{
        id => ~"01000000-0000-7000-8000-000000000000", status => ~"upcoming"
    }),
    CS = asobi_season:changeset(Row, #{status => ~"active"}),
    ?assert(CS#kura_changeset.valid),
    ?assertEqual(~"active", kura_changeset:get_field(CS, status, undefined)).

cast(Overrides) ->
    asobi_season:changeset(#{}, maps:merge(window(), Overrides)).

window() ->
    #{name => ~"Spring Ladder", starts_at => 1000, ends_at => 2000}.
