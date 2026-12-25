-module(asobi_seasons).
-moduledoc """
The domain. Plain Erlang over `asobi_repo`.

A season is a wall-clock window across the whole deployment - a fortnight of
ranked play, a themed event - shared by every match and world. It is the other
clock to asobi's phases, which are per-session and authored in the game script.
The two do not interact.

## Reading one

Game logic asks `current/0` and keys off what it finds:

```erlang
case asobi_seasons:current() of
    {ok, #{name := Name, rewards := Rewards}} -> {ranked, Name, Rewards};
    {error, no_active_season} -> casual
end.
```

`config/1` pulls one key out of the active season's `config` bag, and
`time_remaining/0` counts the window down.

## Advancing one

`advance/1` is the whole lifecycle: every `upcoming` season whose `starts_at`
has passed becomes `active`, and every `active` season whose `ends_at` has
passed becomes `ended`. It takes the clock as an argument so it is testable
without waiting, and `asobi_seasons_manager` calls it once a minute with
`erlang:system_time(millisecond)`.

Both clauses filter on time in SQL rather than loading every row and comparing
in Erlang, so a deployment with a thousand ended seasons reads nothing on a
tick where nothing transitions. The rows that do transition are still read,
because the transition is worth a log line naming the season.

There is no Lua binding, no WebSocket event and no REST endpoint. Seasons are
a server-side primitive: seed a row, read it from game logic.
""".

-include_lib("kernel/include/logger.hrl").

-export([schedule/1, current/0, config/1, upcoming/0, history/0, history/1]).
-export([time_remaining/0, time_remaining/1, advance/0, advance/1]).

-doc "A season row as kura returns it.".
-type season() :: map().

-doc "What one `advance/1` changed, by season id.".
-type transitions() :: #{activated := [binary()], ended := [binary()]}.

-export_type([season/0, transitions/0]).

-define(HISTORY_LIMIT, 20).

%%====================================================================
%% Writing
%%====================================================================

-doc """
Create a season.

`starts_at` and `ends_at` are millisecond epochs. `status` defaults to
`upcoming`, which is almost always what you want: the manager activates it
when the clock reaches `starts_at`. Pass `active` only to start one
immediately.

```erlang
Now = erlang:system_time(millisecond),
{ok, _} = asobi_seasons:schedule(#{
    name => ~"Spring Ladder",
    starts_at => Now,
    ends_at => Now + 14 * 24 * 60 * 60 * 1000,
    config => #{theme => ~"spring"},
    rewards => #{top10 => ~"gold_frame"}
}).
```
""".
-spec schedule(map()) -> {ok, season()} | {error, term()}.
schedule(Params) when is_map(Params) ->
    asobi_repo:insert(asobi_season:changeset(#{}, Params)).

%%====================================================================
%% Reading
%%====================================================================

-doc """
The active season, if there is one.

Nothing stops two seasons overlapping - the table has no exclusion constraint
and asobi's migration is not ours to add one to - so this answers the first
row Postgres returns. Overlapping seasons are an operator error, not a
supported configuration.
""".
-spec current() -> {ok, season()} | {error, no_active_season}.
current() ->
    Q = kura_query:limit(by_status(~"active"), 1),
    case asobi_repo:all(Q) of
        {ok, [Season | _]} -> {ok, Season};
        _ -> {error, no_active_season}
    end.

-doc "One key from the active season's `config`, or `undefined`.".
-spec config(binary()) -> term().
config(Key) ->
    case current() of
        {ok, #{config := Config}} when is_map(Config) -> maps:get(Key, Config, undefined);
        _ -> undefined
    end.

-doc "Scheduled seasons, soonest first.".
-spec upcoming() -> [season()].
upcoming() ->
    Q = kura_query:order_by(by_status(~"upcoming"), [{starts_at, asc}]),
    rows(Q).

-doc "The last 20 ended seasons, most recent first.".
-spec history() -> [season()].
history() ->
    history(?HISTORY_LIMIT).

-doc "The last `Limit` ended seasons, most recent first.".
-spec history(pos_integer()) -> [season()].
history(Limit) when is_integer(Limit), Limit > 0 ->
    Q = kura_query:limit(kura_query:order_by(by_status(~"ended"), [{ends_at, desc}]), Limit),
    rows(Q).

-doc """
Milliseconds left in the active season, or `infinity` when none is active.

`infinity` rather than an error because the caller is normally gating a
countdown: with no season running, nothing is running out.
""".
-spec time_remaining() -> non_neg_integer() | infinity.
time_remaining() ->
    time_remaining(erlang:system_time(millisecond)).

-doc "Milliseconds left in the active season at `Now`, a millisecond epoch, or `infinity` when none is active.".
-spec time_remaining(integer()) -> non_neg_integer() | infinity.
time_remaining(Now) when is_integer(Now) ->
    case current() of
        {ok, #{ends_at := EndsAt}} when is_integer(EndsAt) -> max(0, EndsAt - Now);
        _ -> infinity
    end.

%%====================================================================
%% Advancing
%%====================================================================

-doc "Advance the lifecycle against the current wall clock.".
-spec advance() -> transitions().
advance() ->
    advance(erlang:system_time(millisecond)).

-doc "Advance the lifecycle against `Now`, a millisecond epoch.".
-spec advance(integer()) -> transitions().
advance(Now) when is_integer(Now) ->
    #{
        activated => transition(~"upcoming", ~"active", starts_at, Now, ~"season_activated"),
        ended => transition(~"active", ~"ended", ends_at, Now, ~"season_ended")
    }.

%% Read the due rows, then write them one at a time. `update_all/2` would be
%% one statement, but the operator signal a season carries is its name, and a
%% bulk update cannot log what it moved.
transition(From, To, Boundary, Now, Event) ->
    Q = kura_query:where(by_status(From), {Boundary, '<=', Now}),
    [Id || Season <- rows(Q), Id <- flip(Season, To, Event)].

flip(#{id := Id} = Season, To, Event) ->
    case asobi_repo:update(asobi_season:changeset(Season, #{status => To})) of
        {ok, _} ->
            ?LOG_NOTICE(#{
                msg => Event,
                season_id => Id,
                name => maps:get(name, Season, undefined)
            }),
            [Id];
        {error, Reason} ->
            ?LOG_WARNING(#{
                msg => ~"season_transition_failed",
                season_id => Id,
                status => To,
                reason => Reason
            }),
            []
    end.

%%====================================================================
%% Internal
%%====================================================================

by_status(Status) ->
    kura_query:where(kura_query:from(asobi_season), {status, Status}).

%% A read failure is a database problem, not an empty result set, so it is
%% logged rather than swallowed into the `[]` a caller cannot tell apart.
rows(Q) ->
    case asobi_repo:all(Q) of
        {ok, Seasons} ->
            Seasons;
        {error, Reason} ->
            ?LOG_WARNING(#{msg => ~"season_query_failed", reason => Reason}),
            []
    end.
